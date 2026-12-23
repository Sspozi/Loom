import LoomWorkers
import Foundation

public enum P2BodyType: UInt8 {
    case `static` = 0
    case kinematic = 1
    case dynamic = 2
}

public struct P2BodyDef {
    public var type: P2BodyType = .dynamic
    public var position: V2 = .zero
    public var angle: Float = 0
    public var linearVelocity: V2 = .zero
    public var angularVelocity: Float = 0
    public var linearDamping: Float = 0
    public var angularDamping: Float = 0
    public var gravityScale: Float = 1
    public var bullet = false
    public var fixedRotation = false
    public var awake = true
    public var sleepEnabled = true
    public var userData: Int32 = 0
    public init(type: P2BodyType = .dynamic, position: V2 = .zero, angle: Float = 0) {
        self.type = type
        self.position = position
        self.angle = angle
    }
}

public struct P2ShapeDef {
    public var density: Float = 1
    public var friction: Float = 0.6
    public var restitution: Float = 0
    public var rollingResistance: Float = 0
    public var oneWay = false
    public var sensor = false
    public var categoryBits: UInt32 = 1
    public var maskBits: UInt32 = 0xFFFF_FFFF
    public var events = true
    public var userData: Int32 = 0
    public init(density: Float = 1, friction: Float = 0.6, restitution: Float = 0) {
        self.density = density
        self.friction = friction
        self.restitution = restitution
    }
}

public struct P2ContactEvent: Equatable {
    public var shapeA: Int32
    public var shapeB: Int32
    public var bodyA: Int32
    public var bodyB: Int32
    public var point: V2
    public var speed: Float
}

public struct P2RayHit: Equatable {
    public var shape: Int32
    public var body: Int32
    public var point: V2
    public var normal: V2
    public var fraction: Float
}

struct BodyFlags {
    static let alive: UInt32 = 1
    static let awake: UInt32 = 2
    static let bullet: UInt32 = 4
    static let fixedRotation: UInt32 = 8
    static let fast: UInt32 = 16
    static let sleepEnabled: UInt32 = 32
    static let dynamic: UInt32 = 64
    static let kinematic: UInt32 = 128
}

struct P2BodyState {
    var v: V2 = .zero
    var w: Float = 0
    var flags: UInt32 = 0
    var dp: V2 = .zero
    var dq: V2 = V2(1, 0)

    var velocity: FW {
        get { FW(v.x, v.y, w, Float(bitPattern: flags)) }
        set { v = newValue.lowHalf; w = newValue.z; flags = newValue.w.bitPattern }
    }
    var delta: FW { FW(lowHalf: dp, highHalf: dq) }
}

struct P2BodySim {
    var c: V2 = .zero
    var q: V2 = V2(1, 0)
    var c0: V2 = .zero
    var q0: V2 = V2(1, 0)
    var localCenter: V2 = .zero
    var force: V2 = .zero
    var torque: Float = 0
    var mass: Float = 0
    var invMass: Float = 0
    var inertia: Float = 0
    var invI: Float = 0
    var linearDamping: Float = 0
    var angularDamping: Float = 0
    var gravityScale: Float = 1
    var sleepTime: Float = 0
    var minExtent: Float = 0
    var maxExtent: Float = 0
    var type: P2BodyType = .static
    var firstShape: Int32 = -1
    var firstJoint: Int32 = -1
    var userData: Int32 = 0
    var generation: UInt32 = 0
    @inline(__always) var origin: V2 { c - rotate(q, localCenter) }
    @inline(__always) var transform: P2Transform { P2Transform(p: c - rotate(q, localCenter), q: q) }
}

struct ShapeFlags {
    static let alive: UInt8 = 1
    static let sensor: UInt8 = 2
    static let events: UInt8 = 4
    static let moved: UInt8 = 8
    static let oneWay: UInt8 = 16
}

struct P2ShapeData {
    var body: Int32
    var next: Int32
    var count: Int32
    var radius: Float
    var density: Float
    var friction: Float
    var restitution: Float
    var rollingResistance: Float
    var category: UInt32
    var mask: UInt32
    var flags: UInt8
    var tree: UInt8
    var proxy: Int32
    var fat: P2AABB
    var centroid: V2
    var userData: Int32
}

struct CollideResult {
    static let processed: UInt8 = 1
    static let disjoint: UInt8 = 2
    static let touching: UInt8 = 4
}

struct ContactFlags {
    static let touching: UInt8 = 1
    static let sensor: UInt8 = 2
    static let events: UInt8 = 4
}

struct P2Contact {
    var shapeA: Int32
    var shapeB: Int32
    var bodyA: Int32
    var bodyB: Int32
    var flags: UInt8
    var color: UInt8 = 0
    var friction: Float
    var restitution: Float
    var rollingResistance: Float
    var manifold: P2Manifold
}

public struct P2WorldDef {
    public var gravity = V2(0, -10)
    public var contactHertz: Float = 30
    public var contactDampingRatio: Float = 10
    public var jointHertz: Float = 60
    public var jointDampingRatio: Float = 2
    public var contactPushMaxVelocity: Float = 3
    public var restitutionThreshold: Float = 1
    public var maxLinearSpeed: Float = 400
    public var sleepThreshold: Float = 0.05
    public var timeToSleep: Float = 0.5
    public var enableSleep = true
    public var enableContinuous = true
    public var maxBodies = 1 << 20
    public var workers = 4
    public init(gravity: V2 = V2(0, -10)) { self.gravity = gravity }
}

public struct P2Profile {
    public var pairs: Double = 0
    public var collide: Double = 0
    public var solve: Double = 0
    public var finalize: Double = 0
    public var continuous: Double = 0
    public var sleep: Double = 0
    public var total: Double = 0
    public init(pairs: Double = 0, collide: Double = 0, solve: Double = 0, finalize: Double = 0, continuous: Double = 0, sleep: Double = 0, total: Double = 0) {
        self.pairs = pairs; self.collide = collide; self.solve = solve; self.finalize = finalize; self.continuous = continuous; self.sleep = sleep; self.total = total
    }
}

let p2Workers = WorkerPool(name: "Loom2D")

public final class P2World {
    public var def: P2WorldDef {
        didSet { def = def.validated }
    }
    public var gravity: V2 { get { def.gravity } set { def.gravity = newValue } }

    var states = P2Buffer<P2BodyState>(capacity: 64)
    var sims = P2Buffer<P2BodySim>(capacity: 64)
    var freeBodies = P2Buffer<Int32>(capacity: 16)
    var shapes = P2Buffer<P2ShapeData>(capacity: 64)
    var freeShapes = P2Buffer<Int32>(capacity: 16)
    private var polygons: [P2Poly] = []
    private(set) var geometryRows = 0
    var contacts = P2Buffer<P2Contact>(capacity: 256)
    var pairs = P2PairMap(capacity: 256)
    var staticTree = P2Tree()
    var dynamicTree = P2Tree()
    var moveBuffer = P2Buffer<Int32>(capacity: 64)
    var queryResults = P2Buffer<Int32>(capacity: 64)
    struct VelocityStep {
        var linear: V2
        var angular: Float
        var linearDamping: Float
        var angularDamping: Float
    }
    var velocitySteps: [VelocityStep] = []
    var awake = P2Buffer<Int32>(capacity: 64)
    var fast = P2Buffer<Int32>(capacity: 16)
    var bundles = P2Buffer<P2Bundle>(capacity: 64)
    var bundlePoints = P2Buffer<P2PointW>(capacity: 64)
    var bundleMeta = P2Buffer<Int32>(capacity: 64)
    var colorBits = [UInt32]()
    var colorCounts = P2Buffer<Int32>(capacity: p2ColorCount + 1)
    var colorStart = P2Buffer<Int32>(capacity: p2ColorCount + 2)
    var slots = P2Buffer<Int32>(capacity: 256)
    var collideResults = P2Buffer<UInt8>(capacity: 256)
    var finalizeResults = P2Buffer<UInt8>(capacity: 64)
    var sweepResults = P2Buffer<Float>(capacity: 16)
    private final class BroadPhaseScratch {
        var pairs: [SIMD2<Int32>] = []
        var stack = [Int32](repeating: 0, count: 256)
    }

    private let broadPhase = (0..<p2Workers.maxWorkers).map { _ in BroadPhaseScratch() }
    var joints = P2Buffer<P2Joint>(capacity: 16)
    var freeJoints = P2Buffer<Int32>(capacity: 4)
    var activeJoints = P2Buffer<Int32>(capacity: 16)
    var islandParent = P2Buffer<Int32>(capacity: 64)
    var islandMin = P2Buffer<Float>(capacity: 64)
    var islandAwake = P2Buffer<UInt8>(capacity: 64)
    var beginEvents = [P2ContactEvent]()
    var endEvents = [P2ContactEvent]()
    var sensorBeginEvents = [P2ContactEvent]()
    var sensorEndEvents = [P2ContactEvent]()
    public private(set) var lastAdmissionError: String?
    public private(set) var bodyCount = 0
    public private(set) var awakeBodyCount = 0
    public private(set) var stepCount = 0
    public var profile = P2Profile()
    public var profiling = false
    var groundBodyIndex: Int32?

    public init(_ def: P2WorldDef = P2WorldDef()) {
        self.def = def.validated
    }

    deinit {
        states.free(); sims.free(); freeBodies.free(); shapes.free(); freeShapes.free()
        contacts.free(); staticTree.free(); dynamicTree.free(); moveBuffer.free(); queryResults.free()
        awake.free(); fast.free(); bundles.free(); bundlePoints.free(); bundleMeta.free(); colorCounts.free(); colorStart.free(); slots.free(); collideResults.free(); finalizeResults.free(); sweepResults.free(); joints.free(); freeJoints.free(); activeJoints.free()
        islandParent.free(); islandMin.free(); islandAwake.free()
    }

    public var memoryReport: [(String, Int)] {
        [
            ("states", states.bytes),
            ("sims", sims.bytes),
            ("freeBodies", freeBodies.bytes),
            ("shapes", shapes.bytes),
            ("freeShapes", freeShapes.bytes),
            ("polygons", polygons.capacity * MemoryLayout<P2Poly>.stride),
            ("contacts", contacts.bytes),
            ("pairs", pairs.bytes),
            ("staticTree.nodes", staticTree.nodes.bytes),
            ("dynamicTree.nodes", dynamicTree.nodes.bytes),
            ("staticTree.stack", staticTree.stack.bytes),
            ("dynamicTree.stack", dynamicTree.stack.bytes),
            ("moveBuffer", moveBuffer.bytes),
            ("pairOut", broadPhase.reduce(0) { $0 + $1.pairs.capacity * MemoryLayout<SIMD2<Int32>>.stride + $1.stack.capacity * MemoryLayout<Int32>.stride }),
            ("queryResults", queryResults.bytes),
            ("awake", awake.bytes),
            ("velocitySteps", velocitySteps.capacity * MemoryLayout<VelocityStep>.stride),
            ("fast", fast.bytes),
            ("bundles", bundles.bytes),
            ("bundlePoints", bundlePoints.bytes),
            ("bundleMeta", bundleMeta.bytes),
            ("colorBits", colorBits.capacity * MemoryLayout<UInt32>.stride),
            ("colorCounts", colorCounts.bytes),
            ("colorStart", colorStart.bytes),
            ("slots", slots.bytes),
            ("collideResults", collideResults.bytes),
            ("finalizeResults", finalizeResults.bytes),
            ("sweepResults", sweepResults.bytes),
            ("joints", joints.bytes),
            ("activeJoints", activeJoints.bytes),
            ("islandParent", islandParent.bytes),
            ("islandMin", islandMin.bytes),
            ("islandAwake", islandAwake.bytes),
            ("beginEvents", beginEvents.capacity * MemoryLayout<P2ContactEvent>.stride),
            ("endEvents", endEvents.capacity * MemoryLayout<P2ContactEvent>.stride),
            ("sensorBeginEvents", sensorBeginEvents.capacity * MemoryLayout<P2ContactEvent>.stride),
            ("sensorEndEvents", sensorEndEvents.capacity * MemoryLayout<P2ContactEvent>.stride)
        ]
    }

    public var memoryBytes: Int { memoryReport.reduce(0) { $0 + $1.1 } }

    public var contactCount: Int { contacts.count }
    public var solverStats: (touching: Int, onePoint: Int, bundles: Int, bundleLanes: Int) {
        var touching = 0, one = 0
        for i in 0..<contacts.count where contacts[i].flags & (ContactFlags.touching | ContactFlags.sensor) == ContactFlags.touching {
            touching += 1
            if contacts[i].manifold.count == 1 { one += 1 }
        }
        var lanes = 0
        for k in 0..<slots.count where slots[k] >= 0 { lanes += 1 }
        return (touching, one, bundles.count, lanes)
    }
    public var touchingContactCount: Int {
        var n = 0
        for i in 0..<contacts.count where contacts[i].flags & ContactFlags.touching != 0 && contacts[i].flags & ContactFlags.sensor == 0 { n += 1 }
        return n
    }

    @inline(never) func rejectAdmission(_ description: String) -> Int32 {
        lastAdmissionError = description
        return -1
    }

    // MARK: bodies

    @discardableResult
    public func createBody(_ d: P2BodyDef) -> Int32 {
        insertBody(d, isGround: false)
    }

    func insertBody(_ d: P2BodyDef, isGround: Bool) -> Int32 {
        let occupied = bodyCount - (groundBodyIndex == nil ? 0 : 1)
        guard isGround || occupied < def.maxBodies, p2Valid(d.position), p2Valid(d.angle),
              p2Valid(d.linearVelocity), p2Valid(d.angularVelocity), p2Valid(d.linearDamping),
              p2Valid(d.angularDamping), p2Valid(d.gravityScale) else { return rejectAdmission("Invalid body definition or body limit reached") }
        var flags = BodyFlags.alive
        if d.type == .dynamic { flags |= BodyFlags.dynamic }
        if d.type == .kinematic { flags |= BodyFlags.kinematic }
        if d.type != .static && d.awake { flags |= BodyFlags.awake }
        if d.bullet { flags |= BodyFlags.bullet }
        if d.fixedRotation { flags |= BodyFlags.fixedRotation }
        if d.sleepEnabled { flags |= BodyFlags.sleepEnabled }
        let q = rotation(d.angle)
        let p = d.position
        var sim = P2BodySim()
        sim.c = p; sim.q = q; sim.c0 = p; sim.q0 = q
        sim.linearDamping = max(0, d.linearDamping)
        sim.angularDamping = max(0, d.angularDamping)
        sim.gravityScale = d.gravityScale
        sim.type = d.type
        sim.userData = d.userData
        var st = P2BodyState()
        st.flags = flags
        if d.type != .static {
            st.v = d.linearVelocity
            st.w = d.fixedRotation ? 0 : d.angularVelocity
        }
        let id: Int32
        if freeBodies.count > 0 {
            id = freeBodies[freeBodies.count - 1]
            freeBodies.removeLast()
            sim.generation = sims[id].generation &+ 1
            sims[id] = sim
            states[id] = st
        } else {
            id = Int32(sims.count)
            sims.append(sim)
            states.append(st)
        }
        bodyCount += 1
        if st.flags & BodyFlags.awake != 0 { awakeBodyCount += 1 }
        return id
    }

    public func isValid(_ body: Int32) -> Bool { body >= 0 && Int(body) < sims.count && states[body].flags & BodyFlags.alive != 0 }

    public func destroyBody(_ body: Int32) {
        guard isValid(body), body != groundBodyIndex else { return }
        var j = sims[body].firstJoint
        while j != -1 {
            let next = joints[j].bodyA == body ? joints[j].nextA : joints[j].nextB
            destroyJoint(j)
            j = next
        }
        var i = contacts.count - 1
        while i >= 0 {
            if contacts[i].bodyA == body || contacts[i].bodyB == body {
                let other = contacts[i].bodyA == body ? contacts[i].bodyB : contacts[i].bodyA
                if contacts[i].flags & ContactFlags.touching != 0 { wake(other) }
                destroyContact(i, report: true)
            }
            i -= 1
        }
        var s = sims[body].firstShape
        while s != -1 {
            let next = shapes[s].next
            if shapes[s].tree == 0 { staticTree.remove(shapes[s].proxy) } else { dynamicTree.remove(shapes[s].proxy) }
            geometryRows -= Int(shapes[s].count)
            shapes[s].flags &= ShapeFlags.moved
            freeShapes.append(s)
            s = next
        }
        sims[body].firstShape = -1
        if states[body].flags & BodyFlags.awake != 0 { awakeBodyCount = max(0, awakeBodyCount - 1) }
        states[body].flags = 0
        freeBodies.append(body)
        bodyCount -= 1
    }

    @inline(__always) func inRange(_ body: Int32) -> Bool { UInt32(bitPattern: body) < UInt32(truncatingIfNeeded: sims.count) }

    public func bodyType(_ body: Int32) -> P2BodyType { inRange(body) ? sims[body].type : .static }
    public func userData(_ body: Int32) -> Int32 { inRange(body) ? sims[body].userData : 0 }
    public func transform(_ body: Int32) -> P2Transform { inRange(body) ? sims[body].transform : P2Transform() }
    public func position(_ body: Int32) -> V2 { inRange(body) ? sims[body].origin : .zero }
    public func center(_ body: Int32) -> V2 { inRange(body) ? sims[body].c : .zero }
    public func angle(_ body: Int32) -> Float { inRange(body) ? atan2(sims[body].q.y, sims[body].q.x) : 0 }
    public func mass(_ body: Int32) -> Float { inRange(body) ? sims[body].mass : 0 }
    public func inertia(_ body: Int32) -> Float { inRange(body) ? sims[body].inertia : 0 }
    public func linearVelocity(_ body: Int32) -> V2 { inRange(body) ? states[body].v : .zero }
    public func angularVelocity(_ body: Int32) -> Float { inRange(body) ? states[body].w : 0 }
    public func isAwake(_ body: Int32) -> Bool { inRange(body) && states[body].flags & BodyFlags.awake != 0 }

    public func interpolatedTransform(_ body: Int32, alpha: Float) -> P2Transform {
        guard inRange(body) else { return P2Transform() }
        let s = sims[body]
        if states[body].flags & BodyFlags.awake == 0 || !(alpha < 1) { return s.transform }
        let alpha = max(0, alpha)
        let q = nlerpRotation(s.q0, s.q, alpha)
        let c = s.c0 + (s.c - s.c0) * alpha
        return P2Transform(p: c - rotate(q, s.localCenter), q: q)
    }

    public func setLinearVelocity(_ body: Int32, _ v: V2) {
        guard isValid(body), sims[body].type != .static, p2Valid(v) else { return }
        wakeOnMotion(body, moving: lengthSquared(v) > 0)
        states[body].v = v
        if lengthSquared(v) > 0 { wake(body) }
    }

    public func setAngularVelocity(_ body: Int32, _ w: Float) {
        guard isValid(body), sims[body].type != .static, p2Valid(w), states[body].flags & BodyFlags.fixedRotation == 0 else { return }
        wakeOnMotion(body, moving: w != 0)
        states[body].w = w
        if w != 0 { wake(body) }
    }

    public func applyLinearImpulse(_ body: Int32, _ impulse: V2, at point: V2? = nil) {
        guard isValid(body), sims[body].type == .dynamic, p2Valid(impulse), point.map({ p2Valid($0) }) ?? true else { return }
        let s = sims[body]
        states[body].v += s.invMass * impulse
        if let p = point { states[body].w += s.invI * cross(p - s.c, impulse) }
        wake(body)
    }

    public func applyAngularImpulse(_ body: Int32, _ impulse: Float) {
        guard isValid(body), sims[body].type == .dynamic, p2Valid(impulse) else { return }
        states[body].w += sims[body].invI * impulse
        wake(body)
    }

    public func applyForce(_ body: Int32, _ force: V2, at point: V2? = nil) {
        guard isValid(body), sims[body].type == .dynamic, p2Valid(force), point.map({ p2Valid($0) }) ?? true else { return }
        sims[body].force += force
        if let p = point { sims[body].torque += cross(p - sims[body].c, force) }
        wake(body)
    }

    public func applyTorque(_ body: Int32, _ torque: Float) {
        guard isValid(body), sims[body].type == .dynamic, p2Valid(torque) else { return }
        sims[body].torque += torque
        wake(body)
    }

    public func setTransform(_ body: Int32, position: V2, angle: Float) {
        guard isValid(body), p2Valid(position), p2Valid(angle) else { return }
        let q = rotation(angle)
        let c = position + rotate(q, sims[body].localCenter)
        let moved = sims[body].c != c || sims[body].q != q
        if moved { wakeDependents(of: body) }
        sims[body].q = q
        sims[body].c = c
        sims[body].c0 = c
        sims[body].q0 = q
        let xf = sims[body].transform
        let margin: Float = sims[body].type == .static ? 0 : p2AABBMargin
        var s = sims[body].firstShape
        while s != -1 {
            let box = shapeAABB(s, xf)
            shapes[s].fat = box.inflated(margin)
            if shapes[s].tree == 0 { staticTree.move(shapes[s].proxy, shapes[s].fat) } else { dynamicTree.move(shapes[s].proxy, shapes[s].fat) }
            markMoved(s)
            s = shapes[s].next
        }
        if moved { wakeDependents(of: body) }
        if sims[body].type != .static { wake(body) }
    }

    private func wakeOnMotion(_ body: Int32, moving: Bool) {
        guard moving, sims[body].type == .kinematic, states[body].v == .zero, states[body].w == 0 else { return }
        wakeDependents(of: body)
    }

    private func wakeDependents(of body: Int32) {
        var joint = sims[body].firstJoint
        while joint != -1 {
            let link = joints[joint]
            wake(link.bodyA == body ? link.bodyB : link.bodyA)
            joint = link.bodyA == body ? link.nextA : link.nextB
        }
        let xf = sims[body].transform
        var shape = sims[body].firstShape
        while shape != -1 {
            if shapes[shape].flags & ShapeFlags.sensor == 0 {
                let box = shapeAABB(shape, xf).inflated(p2SpeculativeDistance)
                dynamicTree.visit(box, stack: &broadPhase[0].stack) { id in
                    let other = shapes[id]
                    guard other.flags & ShapeFlags.sensor == 0, shouldCollide(shape, id),
                          box.overlaps(shapeAABB(id, sims[other.body].transform)) else { return }
                    wake(other.body)
                }
            } else if sims[body].type == .static {
                wakeOverlaps(of: shape)
            }
            shape = shapes[shape].next
        }
    }

    public func wake(_ body: Int32) {
        guard isValid(body), sims[body].type != .static else { return }
        if states[body].flags & BodyFlags.awake == 0 { awakeBodyCount += 1 }
        states[body].flags |= BodyFlags.awake
        sims[body].sleepTime = 0
    }

    public func sleep(_ body: Int32) {
        guard isValid(body), sims[body].type != .static else { return }
        if states[body].flags & BodyFlags.awake != 0 { awakeBodyCount = max(0, awakeBodyCount - 1) }
        states[body].flags &= ~BodyFlags.awake
        states[body].v = .zero
        states[body].w = 0
    }

    // MARK: shapes

    @discardableResult
    public func addShape(_ body: Int32, _ geometry: P2Geometry, _ d: P2ShapeDef = P2ShapeDef()) -> Int32 {
        guard isValid(body), freeShapes.count > 0 || shapes.count < p2MaxShapes,
              geometryRows <= p2MaxGeometryRows - p2MaxPolygonVertices,
              p2Valid(d.density), p2Valid(d.friction), p2Valid(d.restitution), p2Valid(d.rollingResistance),
              let hull = P2GeometryBuilder.hull(geometry) else { return rejectAdmission("Invalid shape geometry, reference or capacity") }
        var polygon = P2Poly(count: hull.points.count, radius: hull.radius)
        for i in hull.points.indices {
            polygon.v[i] = hull.points[i]
            polygon.n[i] = hull.normals[i]
        }
        geometryRows += polygon.count
        var flags = ShapeFlags.alive
        if d.sensor { flags |= ShapeFlags.sensor }
        if d.oneWay { flags |= ShapeFlags.oneWay }
        if d.events { flags |= ShapeFlags.events }
        var data = P2ShapeData(body: body, next: sims[body].firstShape, count: Int32(hull.points.count), radius: hull.radius, density: max(0, d.density.isFinite ? d.density : 0), friction: max(0, d.friction), restitution: max(0, d.restitution), rollingResistance: max(0, d.rollingResistance), category: d.categoryBits, mask: d.maskBits, flags: flags, tree: sims[body].type == .static ? 0 : 1, proxy: -1, fat: P2AABB(lower: .zero, upper: .zero), centroid: hull.centroid, userData: d.userData)
        let id: Int32
        if freeShapes.count > 0 {
            id = freeShapes[freeShapes.count - 1]
            freeShapes.removeLast()
            data.flags |= shapes[id].flags & ShapeFlags.moved
            shapes[id] = data
            polygons[Int(id)] = polygon
        } else {
            id = Int32(shapes.count)
            shapes.append(data)
            polygons.append(polygon)
        }
        sims[body].firstShape = id
        let xf = sims[body].transform
        let margin: Float = sims[body].type == .static ? 0 : p2AABBMargin
        shapes[id].fat = shapeAABB(id, xf).inflated(margin)
        shapes[id].proxy = data.tree == 0 ? staticTree.insert(shapes[id].fat, data: id) : dynamicTree.insert(shapes[id].fat, data: id)
        markMoved(id)
        if sims[body].type == .static || d.sensor { wakeOverlaps(of: id) }
        if sims[body].type != .static { updateMass(body) }
        return id
    }

    private func wakeOverlaps(of shape: Int32) {
        let box = shapeAABB(shape, sims[shapes[shape].body].transform)
        dynamicTree.visit(box, stack: &broadPhase[0].stack) { id in
            let other = shapes[id]
            guard shouldCollide(shape, id), box.overlaps(shapeAABB(id, sims[other.body].transform)) else { return }
            wake(other.body)
        }
    }

    @inline(__always) func isLiveShape(_ shape: Int32) -> Bool {
        shape >= 0 && Int(shape) < shapes.count && shapes[shape].flags & ShapeFlags.alive != 0
    }

    public func shapeUserData(_ shape: Int32) -> Int32 { isLiveShape(shape) ? shapes[shape].userData : 0 }
    public func isSensor(_ shape: Int32) -> Bool { isLiveShape(shape) && shapes[shape].flags & ShapeFlags.sensor != 0 }
    public func shapeBody(_ shape: Int32) -> Int32 { isLiveShape(shape) ? shapes[shape].body : -1 }

    func markMoved(_ s: Int32) {
        if shapes[s].flags & ShapeFlags.moved == 0 {
            shapes[s].flags |= ShapeFlags.moved
            moveBuffer.append(s)
        }
    }

    func updateMass(_ body: Int32) {
        var mass: Float = 0, inertia: Float = 0, center = V2.zero
        var s = sims[body].firstShape
        var hulls: [(P2Hull)] = []
        while s != -1 {
            let sh = shapes[s]
            let h = hull(of: s)
            hulls.append(h)
            if sh.density > 0 {
                let m = P2GeometryBuilder.mass(h, density: sh.density)
                mass += m.mass
                center += m.mass * m.center
                inertia += m.inertia
            }
            s = sh.next
        }
        var sim = sims[body]
        let oldCenter = sim.c
        if sim.type == .dynamic && mass.isFinite && mass >= Float.leastNormalMagnitude {
            center /= mass
            sim.mass = mass
            sim.invMass = 1 / mass
            let iC = inertia - mass * dot(center, center)
            if iC.isFinite && iC >= Float.leastNormalMagnitude && states[body].flags & BodyFlags.fixedRotation == 0 {
                sim.inertia = iC
                sim.invI = 1 / iC
            } else {
                sim.inertia = 0
                sim.invI = 0
            }
        } else {
            center = .zero
            if sim.type == .dynamic {
                sim.mass = 1
                sim.invMass = 1
            } else {
                sim.mass = 0
                sim.invMass = 0
            }
            sim.inertia = 0
            sim.invI = 0
        }
        let origin = sim.origin
        sim.localCenter = center
        sim.c = origin + rotate(sim.q, center)
        sim.c0 = sim.c
        states[body].v += cross(states[body].w, sim.c - oldCenter)
        var minE = Float.infinity, maxE: Float = 0
        for h in hulls {
            let e = P2GeometryBuilder.extents(h, localCenter: center)
            minE = min(minE, e.min)
            maxE = max(maxE, e.max)
        }
        sim.minExtent = minE.isFinite ? minE : 0
        sim.maxExtent = maxE
        sims[body] = sim
    }

    func hull(of s: Int32) -> P2Hull {
        let sh = shapes[s]
        var h = P2Hull()
        for i in 0..<Int(sh.count) {
            h.points.append(polygons[Int(s)].v[i])
            h.normals.append(polygons[Int(s)].n[i])
        }
        h.radius = sh.radius
        h.centroid = sh.centroid
        return h
    }

    @inline(__always) func shapeAABB(_ s: Int32, _ xf: P2Transform) -> P2AABB {
        Self.shapeAABB(shapes[s], xf, polygons, Int(s))
    }

    @inline(__always) private static func shapeAABB(_ sh: P2ShapeData, _ xf: P2Transform, _ polygons: [P2Poly], _ index: Int) -> P2AABB {
        if sh.count == 1 {
            let c = xf.apply(sh.centroid)
            let r = V2(repeating: sh.radius)
            return P2AABB(lower: c - r, upper: c + r)
        }
        let v = polygons[index].v
        if sh.count == 2 {
            let a = xf.apply(v[0]), b = xf.apply(v[1])
            let r = V2(repeating: sh.radius)
            return P2AABB(lower: vmin(a, b) - r, upper: vmax(a, b) + r)
        }
        if sh.count == 4 {
            let x = v.x.lowHalf, y = v.y.lowHalf
            let px = xf.p.x + (xf.q.x * x - xf.q.y * y)
            let py = xf.p.y + (xf.q.y * x + xf.q.x * y)
            let r = V2(repeating: sh.radius)
            return P2AABB(lower: V2(px.min(), py.min()) - r, upper: V2(px.max(), py.max()) + r)
        }
        var lo = xf.apply(v[0]), hi = lo
        for i in 1..<Int(max(sh.count, 1)) where i < Int(sh.count) {
            let p = xf.apply(v[i])
            lo = vmin(lo, p)
            hi = vmax(hi, p)
        }
        let r = V2(sh.radius, sh.radius)
        return P2AABB(lower: lo - r, upper: hi + r)
    }

    public func shapeCount(_ body: Int32) -> Int {
        guard isValid(body) else { return 0 }
        var n = 0
        var s = sims[body].firstShape
        while s != -1 { n += 1; s = shapes[s].next }
        return n
    }

    // MARK: events

    public var contactBeginEvents: [P2ContactEvent] { beginEvents }
    public func contactImpulse(_ event: P2ContactEvent) -> Float {
        guard isLiveShape(event.shapeA), isLiveShape(event.shapeB) else { return 0 }
        let index = pairs.find(pairKey(event.shapeA, event.shapeB))
        guard index >= 0, Int(index) < contacts.count else { return 0 }
        let m = contacts[Int(index)].manifold
        return (m.count > 0 ? m.p0.maxNormalImpulse : 0) + (m.count > 1 ? m.p1.maxNormalImpulse : 0)
    }

    public func visitContactImpulses(_ visit: (Int32, Int32, Float) -> Void) {
        var i = 0
        while i < contacts.count {
            let c = contacts[i]
            i += 1
            guard c.flags & (ContactFlags.touching | ContactFlags.sensor) == ContactFlags.touching else { continue }
            guard isAwake(c.bodyA) || isAwake(c.bodyB) else { continue }
            let m = c.manifold
            let impulse = (m.count > 0 ? m.p0.maxNormalImpulse : 0) + (m.count > 1 ? m.p1.maxNormalImpulse : 0)
            if impulse > 0 { visit(c.bodyA, c.bodyB, impulse) }
        }
    }

    public func region(_ lower: V2, _ upper: V2, limit: Int = 64) -> [Int32] {
        guard p2Valid(lower), p2Valid(upper), limit > 0 else { return [] }
        queryResults.removeAll()
        let box = P2AABB(lower: vmin(lower, upper), upper: vmax(lower, upper))
        dynamicTree.query(box, into: &queryResults)
        staticTree.query(box, into: &queryResults)
        var result: [Int32] = []
        for i in 0..<queryResults.count {
            let s = queryResults[i], body = shapes[s].body
            if shapeAABB(s, sims[body].transform).overlaps(box), !result.contains(body) {
                result.append(body)
                if result.count == limit { break }
            }
        }
        return result.sorted()
    }

    public var contactEndEvents: [P2ContactEvent] { endEvents }
    public var sensorBeginEventsList: [P2ContactEvent] { sensorBeginEvents }
    public var sensorEndEventsList: [P2ContactEvent] { sensorEndEvents }

    // MARK: step

    @inline(__always) func now() -> UInt64 { profiling ? DispatchTime.now().uptimeNanoseconds : 0 }

    public func step(_ dt: Float, substeps: Int = 4) {
        beginEvents.removeAll(keepingCapacity: true)
        endEvents.removeAll(keepingCapacity: true)
        sensorBeginEvents.removeAll(keepingCapacity: true)
        sensorEndEvents.removeAll(keepingCapacity: true)
        guard dt >= 1e-7, dt <= 1 else { return }
        stepCount += 1
        let t0 = now()
        updatePairs()
        let t1 = now()
        collide()
        let t2 = now()
        awake.removeAll()
        let bodyTotal = sims.count
        for i in 0..<bodyTotal where states[i].flags & (BodyFlags.awake | BodyFlags.alive) == (BodyFlags.awake | BodyFlags.alive) {
            awake.append(Int32(i))
        }
        awakeBodyCount = awake.count
        guard awake.count > 0 else {
            if profiling { profile = P2Profile(pairs: Double(t1 - t0) / 1e6, collide: Double(t2 - t1) / 1e6, total: Double(t2 - t0) / 1e6) }
            return
        }
        solve(dt, max(1, min(substeps, 16)))
        let t3 = now()
        finalize(dt)
        let t4 = now()
        if fast.count > 0 { continuous() }
        let t5 = now()
        if def.enableSleep { sleepIslands(dt) }
        let t6 = now()
        if profiling {
            profile = P2Profile(pairs: Double(t1 - t0) / 1e6, collide: Double(t2 - t1) / 1e6, solve: Double(t3 - t2) / 1e6, finalize: Double(t4 - t3) / 1e6, continuous: Double(t5 - t4) / 1e6, sleep: Double(t6 - t5) / 1e6, total: Double(t6 - t0) / 1e6)
        }
    }

    @inline(__always) func shouldCollide(_ a: Int32, _ b: Int32) -> Bool {
        let sa = shapes[a], sb = shapes[b]
        if sa.body == sb.body { return false }
        if sa.category & sb.mask == 0 || sb.category & sa.mask == 0 { return false }
        let ta = sims[sa.body].type, tb = sims[sb.body].type
        if sa.flags & ShapeFlags.sensor != 0 && sb.flags & ShapeFlags.sensor != 0 { return false }
        if ta != .dynamic && tb != .dynamic {
            guard (sa.flags | sb.flags) & ShapeFlags.sensor != 0, ta == .kinematic || tb == .kinematic else { return false }
        }
        var j = sims[sa.body].firstJoint
        while j != -1 {
            let jt = joints[j]
            if !jt.collideConnected && ((jt.bodyA == sa.body && jt.bodyB == sb.body) || (jt.bodyB == sa.body && jt.bodyA == sb.body)) { return false }
            j = jt.bodyA == sa.body ? jt.nextA : jt.nextB
        }
        return true
    }

    func updatePairs() {
        let n = moveBuffer.count
        guard n > 0 else { return }
        let workers = n >= 256 ? max(1, min(def.workers, p2Workers.maxWorkers)) : 1
        let blocks = workers
        let moves = moveBuffer
        let sh = shapes
        let sm = sims
        let blockSize = (n + blocks - 1) / blocks
        let existing = pairs
        @inline(__always) func collect(_ lo: Int, _ hi: Int, _ output: inout [SIMD2<Int32>], _ stack: inout [Int32]) {
            output.removeAll(keepingCapacity: true)
            for m in lo..<hi {
                let s = moves[m]
                guard sh[Int(s)].flags & ShapeFlags.alive != 0 else { continue }
                let box = sh[Int(s)].fat
                @inline(__always) func candidate(_ t: Int32) {
                    if t == s { return }
                    if existing.find(pairKey(s, t)) != -1 { return }
                    guard self.shouldCollide(s, t) else { return }
                    if output.count < p2MaxContacts { output.append(SIMD2(s, t)) }
                }
                dynamicTree.visit(box, stack: &stack) { candidate($0) }
                if sh[Int(s)].tree != 0 && sm[Int(sh[Int(s)].body)].type != .static { staticTree.visit(box, stack: &stack) { candidate($0) } }
            }
        }
        @inline(__always) func find(_ lo: Int, _ hi: Int) {
            let scratch = broadPhase[lo / blockSize]
            collect(lo, hi, &scratch.pairs, &scratch.stack)
        }
        if workers > 1 {
            p2Workers.run(workers: workers) { worker, sync in
                let r = StageRunner(sync: sync, worker: worker, workers: workers)
                r.distribute(n, block: blockSize) { lo, hi in find(lo, hi) }
            }
        } else {
            find(0, n)
        }
        for m in 0..<n { shapes[moves[m]].flags &= ~ShapeFlags.moved }
        for b in 0..<blocks {
            for p in broadPhase[b].pairs {
                let key = pairKey(p.x, p.y)
                if pairs.find(key) != -1 { continue }
                createContact(p.x, p.y, key)
            }
        }
        moveBuffer.removeAll()
    }

    func createContact(_ s: Int32, _ t: Int32, _ key: UInt64) {
        guard contacts.count < p2MaxContacts else { return }
        var a = s, b = t
        if shapes[a].count == 1 && shapes[b].count > 1 { swap(&a, &b) }
        let sa = shapes[a], sb = shapes[b]
        var flags: UInt8 = 0
        if sa.flags & ShapeFlags.sensor != 0 || sb.flags & ShapeFlags.sensor != 0 { flags |= ContactFlags.sensor }
        if sa.flags & ShapeFlags.events != 0 || sb.flags & ShapeFlags.events != 0 { flags |= ContactFlags.events }
        let c = P2Contact(shapeA: a, shapeB: b, bodyA: sa.body, bodyB: sb.body, flags: flags, color: 0, friction: (sa.friction * sb.friction).squareRoot(), restitution: max(sa.restitution, sb.restitution), rollingResistance: max(sa.rollingResistance, sb.rollingResistance), manifold: P2Manifold())
        pairs.insert(key, Int32(contacts.count))
        contacts.append(c)
    }

    func destroyContact(_ i: Int, report: Bool) {
        let c = contacts[i]
        if report && c.flags & ContactFlags.touching != 0 && c.flags & ContactFlags.events != 0 {
            let e = P2ContactEvent(shapeA: c.shapeA, shapeB: c.shapeB, bodyA: c.bodyA, bodyB: c.bodyB, point: sims[c.bodyA].c + c.manifold.p0.anchorA, speed: 0)
            if c.flags & ContactFlags.sensor != 0 { sensorEndEvents.append(e) } else { endEvents.append(e) }
        }
        pairs.remove(pairKey(c.shapeA, c.shapeB))
        let last = contacts.count - 1
        if i != last {
            let moved = contacts[last]
            pairs.update(pairKey(moved.shapeA, moved.shapeB), Int32(i))
        }
        contacts.swapRemove(i)
    }

    func updateContact(_ i: Int, _ polygons: [P2Poly], _ st: P2Buffer<P2BodyState>, _ sm: P2Buffer<P2BodySim>, _ sh: P2Buffer<P2ShapeData>, _ contacts: P2Buffer<P2Contact>) -> UInt8 {
        let c = contacts[i]
        if (st[Int(c.bodyA)].flags | st[Int(c.bodyB)].flags) & BodyFlags.awake == 0 { return 0 }
        if !sh[Int(c.shapeA)].fat.overlaps(sh[Int(c.shapeB)].fat) { return CollideResult.processed | CollideResult.disjoint }
        let xfA = sm[Int(c.bodyA)].transform, xfB = sm[Int(c.bodyB)].transform
        if c.flags & ContactFlags.sensor != 0 {
            return CollideResult.processed | (sensorOverlap(c.shapeA, xfA, c.shapeB, xfB) ? CollideResult.touching : 0)
        }
        if (sh[Int(c.shapeA)].flags | sh[Int(c.shapeB)].flags) & ShapeFlags.oneWay != 0 {
            let first = sh[Int(c.shapeA)].flags & ShapeFlags.oneWay != 0
            let platform = first ? c.shapeA : c.shapeB
            let other = first ? c.shapeB : c.shapeA
            let otherBody = first ? c.bodyB : c.bodyA
            let top = shapeAABB(platform, first ? xfA : xfB).lower.y
            let previous = sm[otherBody]
            let oldTransform = P2Transform(p: previous.c0 - rotate(previous.q0, previous.localCenter), q: previous.q0)
            if c.flags & ContactFlags.touching == 0,
               shapeAABB(other, oldTransform).upper.y > top + 2 * p2LinearSlop || st[otherBody].v.y < 0 {
                contacts[i].manifold = P2Manifold()
                return CollideResult.processed
            }
        }
        let pa = polygons[Int(c.shapeA)], pb = polygons[Int(c.shapeB)]
        var m: P2Manifold
        if pa.count == 1 && pb.count == 1 {
            m = P2Collide.circles(pa, xfA, pb, xfB)
        } else if pb.count == 1 {
            m = P2Collide.polygonCircle(pa, xfA, pb, xfB)
        } else {
            m = P2Collide.polygons(pa, xfA, pb, xfB)
        }
        let cA = sm[Int(c.bodyA)].c, cB = sm[Int(c.bodyB)].c
        let old = c.manifold
        if m.count > 0 {
            m.p0.anchorB = m.p0.worldPoint - cB
            m.p0.anchorA = m.p0.worldPoint - cA
            matchImpulse(&m.p0, old)
            if m.count > 1 {
                m.p1.anchorB = m.p1.worldPoint - cB
                m.p1.anchorA = m.p1.worldPoint - cA
                matchImpulse(&m.p1, old)
            }
        }
        contacts[i].manifold = m
        return CollideResult.processed | (m.count > 0 ? CollideResult.touching : 0)
    }

    func collide() {
        let count = contacts.count
        collideResults.resize(count, 0)
        let results = collideResults
        let polygons = self.polygons
        let states = self.states, sims = self.sims, shapes = self.shapes, contactRows = self.contacts
        let workers = count >= 2048 ? max(1, min(def.workers, p2Workers.maxWorkers)) : 1
        if workers > 1 {
            p2Workers.run(workers: workers) { worker, sync in
                if worker == workers - 1 { self.dynamicTree.rebuild() }
                let r = StageRunner(sync: sync, worker: worker, workers: workers)
                r.distribute(count, block: 64) { lo, hi in
                    for i in lo..<hi { results[i] = self.updateContact(i, polygons, states, sims, shapes, contactRows) }
                }
            }
        } else {
            dynamicTree.rebuild()
            for i in 0..<count { results[i] = updateContact(i, polygons, states, sims, shapes, contactRows) }
        }
        var i = count - 1
        let awakeMask = BodyFlags.awake
        while i >= 0 {
            defer { i -= 1 }
            let result = results[i]
            guard result & CollideResult.processed != 0 else { continue }
            if result & CollideResult.disjoint != 0 {
                destroyContact(i, report: true)
                continue
            }
            let c = contacts[i]
            let fa = states[c.bodyA].flags, fb = states[c.bodyB].flags
            let wasTouching = c.flags & ContactFlags.touching != 0
            let touching = result & CollideResult.touching != 0
            if touching {
                contacts[i].flags |= ContactFlags.touching
            } else {
                contacts[i].flags &= ~ContactFlags.touching
            }
            if touching != wasTouching {
                if touching {
                    if fa & awakeMask == 0 { wake(c.bodyA) }
                    if fb & awakeMask == 0 { wake(c.bodyB) }
                }
                if c.flags & ContactFlags.events != 0 {
                    let m = c.manifold
                    var speed: Float = 0
                    if touching && c.flags & ContactFlags.sensor == 0 {
                        let rA = m.p0.anchorA, rB = m.p0.anchorB
                        let dv = states[c.bodyB].v + cross(states[c.bodyB].w, rB) - states[c.bodyA].v - cross(states[c.bodyA].w, rA)
                        speed = -dot(dv, m.normal)
                    }
                    let e = P2ContactEvent(shapeA: c.shapeA, shapeB: c.shapeB, bodyA: c.bodyA, bodyB: c.bodyB, point: sims[c.bodyA].c + m.p0.anchorA, speed: speed)
                    if c.flags & ContactFlags.sensor != 0 {
                        if touching { sensorBeginEvents.append(e) } else { sensorEndEvents.append(e) }
                    } else {
                        if touching { beginEvents.append(e) } else { endEvents.append(e) }
                    }
                }
            }
        }
    }

    @inline(__always) func matchImpulse(_ p: inout P2ManifoldPoint, _ old: P2Manifold) {
        if old.count > 0 && old.p0.id == p.id {
            p.normalImpulse = old.p0.normalImpulse
            p.tangentImpulse = old.p0.tangentImpulse
        } else if old.count > 1 && old.p1.id == p.id {
            p.normalImpulse = old.p1.normalImpulse
            p.tangentImpulse = old.p1.tangentImpulse
        }
    }

    func worldPoly(_ s: Int32, _ xf: P2Transform) -> P2Vertices {
        polygons[Int(s)].v.transformed(xf)
    }

    func shapeDistance(_ a: Int32, _ xfA: P2Transform, _ b: Int32, _ xfB: P2Transform) -> (pA: V2, pB: V2, distance: Float) {
        P2Distance.distance(worldPoly(a, xfA), Int(shapes[a].count), worldPoly(b, xfB), Int(shapes[b].count))
    }

    func sensorOverlap(_ a: Int32, _ xfA: P2Transform, _ b: Int32, _ xfB: P2Transform) -> Bool {
        shapeDistance(a, xfA, b, xfB).distance <= shapes[a].radius + shapes[b].radius
    }

    // MARK: solver

    func solve(_ dt: Float, _ substeps: Int) {
        let h = dt / Float(substeps)
        let invH = 1 / h
        let contactHertz = min(def.contactHertz, 0.25 * Float(substeps) / dt)
        let soft = P2Softness(hertz: contactHertz, zeta: def.contactDampingRatio, h: h)
        let staticSoft = P2Softness(hertz: 2 * contactHertz, zeta: def.contactDampingRatio, h: h)
        let jointSoft = P2Softness(hertz: 2 * def.contactHertz, zeta: def.jointDampingRatio, h: h)

        let st = states
        let sm = sims
        let g = def.gravity
        var steps: [VelocityStep] = []
        swap(&steps, &velocitySteps)
        steps.removeAll(keepingCapacity: true)
        steps.reserveCapacity(awake.count)
        for k in 0..<awake.count {
            let i = Int(awake[k])
            let s = sm[i]
            steps.append(VelocityStep(linear: h * s.invMass * (s.mass * s.gravityScale * g + s.force),
                                      angular: h * s.invI * s.torque, linearDamping: 1 / (1 + h * s.linearDamping),
                                      angularDamping: 1 / (1 + h * s.angularDamping)))
            sm[i].c0 = sm[i].c
            sm[i].q0 = sm[i].q
            st[i].dp = .zero
            st[i].dq = V2(1, 0)
        }

        prepareJoints(dt: dt, h: h, soft: jointSoft)
        colorContacts()
        let bundleCount = bundles.count
        let awakeCount = awake.count
        let workers = bundleCount >= 512 ? max(1, min(def.workers, p2Workers.maxWorkers)) : 1
        let kernels = P2ContactKernels(st: states, bundles: bundles, points: bundlePoints)
        let awakeList = awake
        let maxAngular = 0.25 * Float.pi * invH
        let maxLinear = def.maxLinearSpeed
        let maxBias = def.contactPushMaxVelocity
        let threshold = def.restitutionThreshold
        let starts = colorStart
        let overflowStart = Int(starts[2 * p2OverflowColor]), overflowEnd = Int(starts[2 * p2OverflowColor + 2])
        p2Workers.run(workers: workers) { worker, sync in
            var r = StageRunner(sync: sync, worker: worker, workers: workers)
            @inline(__always) func colors(_ serialFirst: () -> Void, _ body: (Int) -> Void) {
                if workers == 1 {
                    serialFirst()
                    for k in overflowStart..<overflowEnd { body(k) }
                    for k in 0..<overflowStart { body(k) }
                    return
                }
                r.serial {
                    serialFirst()
                    for k in overflowStart..<overflowEnd { body(k) }
                }
                for c in 0..<p2ColorCount {
                    let lo = Int(starts[2 * c]), hi = Int(starts[2 * c + 2])
                    guard hi > lo else { continue }
                    r.parallel(hi - lo, block: max(4, (hi - lo + workers - 1) / workers)) { a, b in
                        for k in (lo + a)..<(lo + b) { body(k) }
                    }
                }
            }
            r.parallel(bundleCount, block: max(32, (bundleCount + workers - 1) / workers)) { lo, hi in
                self.prepareBundles(lo..<hi, soft: soft, staticSoft: staticSoft)
            }
            for _ in 0..<substeps {
                r.parallel(awakeCount, block: max(256, (awakeCount + workers - 1) / workers)) { lo, hi in
                    for k in lo..<hi {
                        let i = Int(awakeList[k])
                        guard st[i].flags & BodyFlags.dynamic != 0 else { continue }
                        let step = steps[k]
                        var v = st[i].v * step.linearDamping + step.linear
                        var w = st[i].w * step.angularDamping + step.angular
                        if w * w > maxAngular * maxAngular { w = w > 0 ? maxAngular : -maxAngular }
                        let vv = lengthSquared(v)
                        if vv > maxLinear * maxLinear { v *= maxLinear / vv.squareRoot() }
                        st[i].v = v
                        st[i].w = w
                    }
                }
                colors({ self.warmStartJoints() }) { kernels.warmStart($0) }
                colors({ self.solveJoints(useBias: true) }) { kernels.solve($0, invH: invH, maxBias: maxBias, useBias: true) }
                r.parallel(awakeCount, block: max(256, (awakeCount + workers - 1) / workers)) { lo, hi in
                    for k in lo..<hi {
                        let i = Int(awakeList[k])
                        st[i].dq = integrateRotation(st[i].dq, h * st[i].w)
                        st[i].dp += h * st[i].v
                    }
                }
                colors({ self.solveJoints(useBias: false) }) { kernels.solve($0, invH: invH, maxBias: maxBias, useBias: false) }
            }
            colors({}) { kernels.restitution($0, threshold: threshold) }
            r.parallel(bundleCount, block: max(64, (bundleCount + workers - 1) / workers)) { lo, hi in
                self.storeBundles(lo..<hi)
            }
        }
        velocitySteps = steps
        storeJointImpulses()
    }

    // MARK: finalize, continuous, sleep

    func finalize(_ dt: Float) {
        let st = states
        let sm = sims
        let sh = shapes
        let threshold = def.sleepThreshold
        let continuousOn = def.enableContinuous
        let awakeList = awake
        let count = awake.count
        finalizeResults.resize(count, 0)
        let results = finalizeResults
        let polygons = self.polygons
        @inline(__always) func run(_ lo: Int, _ hi: Int) {
            for k in lo..<hi {
                let i = Int(awakeList[k])
                let state = st[i]
                sm[i].c = sm[i].c0 + state.dp
                sm[i].q = normalize(mulRot(state.dq, sm[i].q0))
                sm[i].force = .zero
                sm[i].torque = 0
                let v = state.v, w = state.w
                let maxExtent = sm[i].maxExtent
                let travels = state.flags & BodyFlags.kinematic != 0
                    && ((v != .zero && sm[i].c != sm[i].c0) || (w != 0 && sm[i].q != normalize(sm[i].q0)))
                if travels || state.flags & BodyFlags.sleepEnabled == 0 || lengthSquared(v) > threshold * threshold || w * w * maxExtent * maxExtent > threshold * threshold {
                    sm[i].sleepTime = 0
                } else {
                    sm[i].sleepTime += dt
                }
                if continuousOn && state.flags & BodyFlags.dynamic != 0 {
                    let maxVelocity = length(v) * dt + abs(w) * dt * maxExtent
                    if sm[i].minExtent * 0.5 < maxVelocity || (state.flags & BodyFlags.bullet != 0 && sm[i].minExtent < maxVelocity) {
                        results[k] = 2
                        continue
                    }
                }
                let xf = sm[i].transform
                var moved: UInt8 = 0
                var s = sm[i].firstShape
                while s != -1 {
                    let shape = sh[s]
                    if !shape.fat.contains(Self.shapeAABB(shape, xf, polygons, Int(s))) { moved = 1; break }
                    s = shape.next
                }
                results[k] = moved
            }
        }
        let workers = count >= 1024 ? max(1, min(def.workers, p2Workers.maxWorkers)) : 1
        if workers > 1 {
            p2Workers.run(workers: workers) { worker, sync in
                let r = StageRunner(sync: sync, worker: worker, workers: workers)
                r.distribute(count, block: 256) { lo, hi in run(lo, hi) }
            }
        } else {
            run(0, count)
        }
        fast.removeAll()
        for k in 0..<count {
            let result = results[k]
            if result == 2 {
                fast.append(awakeList[k])
            } else if result == 1 {
                updateBodyAABBs(awakeList[k], dt: dt)
            }
        }
    }

    @inline(__always) func updateBodyAABBs(_ body: Int32, dt: Float = 0) {
        let xf = sims[body].transform
        let d = 2 * dt * states[body].v
        var s = sims[body].firstShape
        while s != -1 {
            let box = shapeAABB(s, xf)
            if !shapes[s].fat.contains(box) {
                var fat = box.inflated(p2AABBMargin)
                fat.lower += vmin(d, .zero)
                fat.upper += vmax(d, .zero)
                shapes[s].fat = fat
                dynamicTree.enlarge(shapes[s].proxy, fat)
                markMoved(s)
            }
            s = shapes[s].next
        }
    }

    func sweep(_ body: Int32, stack: inout [Int32]) -> Float {
        let isBullet = states[body].flags & BodyFlags.bullet != 0
        let s0 = sims[body]
        let xf1 = P2Transform(p: s0.c0 - rotate(s0.q0, s0.localCenter), q: s0.q0)
        let xf2 = s0.transform
        var box: P2AABB?
        var s = s0.firstShape
        while s != -1 {
            if shapes[s].flags & ShapeFlags.sensor == 0 {
                let b = shapeAABB(s, xf1).union(shapeAABB(s, xf2))
                box = box.map { $0.union(b) } ?? b
            }
            s = shapes[s].next
        }
        guard let sweepBox = box else { return 1 }
        var tMin: Float = 1
        @inline(__always) func visit(_ other: Int32) {
            let ob = shapes[other].body
            if ob == body || shapes[other].flags & ShapeFlags.sensor != 0 { return }
            if sims[ob].type == .dynamic && (states[ob].flags & BodyFlags.bullet != 0) { return }
            let oxf = sims[ob].transform
            var s = s0.firstShape
            while s != -1 {
                if shapes[s].flags & ShapeFlags.sensor == 0 && shouldCollide(s, other) {
                    if shapes[other].flags & ShapeFlags.oneWay != 0,
                       xf2.p.y < xf1.p.y || shapeAABB(s, xf1).upper.y > shapeAABB(other, oxf).lower.y + 2 * p2LinearSlop {
                        s = shapes[s].next
                        continue
                    }
                    let t = timeOfImpact(s, s0, other, oxf, tMax: tMin)
                    if t < tMin { tMin = t }
                }
                s = shapes[s].next
            }
        }
        staticTree.visit(sweepBox, stack: &stack) { visit($0) }
        if isBullet { dynamicTree.visit(sweepBox, stack: &stack) { visit($0) } }
        return tMin
    }

    func continuous() {
        let count = fast.count
        sweepResults.resize(count, 0)
        let results = sweepResults
        let list = fast
        let workers = count >= 64 ? max(1, min(def.workers, p2Workers.maxWorkers)) : 1
        if workers > 1 {
            p2Workers.run(workers: workers) { worker, sync in
                let r = StageRunner(sync: sync, worker: worker, workers: workers)
                r.distribute(count, block: 16) { lo, hi in
                    for k in lo..<hi { results[k] = self.sweep(list[k], stack: &self.broadPhase[worker].stack) }
                }
            }
        } else {
            for k in 0..<count { results[k] = sweep(list[k], stack: &broadPhase[0].stack) }
        }
        for k in 0..<count {
            let body = list[k]
            let tMin = results[k]
            if tMin < 1 {
                let s0 = sims[body]
                sims[body].q = nlerpRotation(s0.q0, s0.q, tMin)
                sims[body].c = s0.c0 + (s0.c - s0.c0) * tMin
            }
            updateBodyAABBs(body)
        }
    }

    func timeOfImpact(_ s: Int32, _ sim: P2BodySim, _ other: Int32, _ oxf: P2Transform, tMax: Float) -> Float {
        let rA = shapes[s].radius, rB = shapes[other].radius
        let target = max(p2LinearSlop, 0)
        let tolerance = 0.25 * p2LinearSlop
        let dAngle = abs(relativeAngle(sim.q, sim.q0))
        let dCenter = length(sim.c - sim.c0)
        var extent: Float = 0
        let v = polygons[Int(s)].v
        for i in 0..<Int(shapes[s].count) { extent = max(extent, length(v[i] - sim.localCenter)) }
        let bound = dCenter + dAngle * (extent + rA)
        guard bound > 1e-9 else { return 1 }
        var t: Float = 0
        for iter in 0..<30 {
            let q = nlerpRotation(sim.q0, sim.q, t)
            let c = sim.c0 + (sim.c - sim.c0) * t
            let xf = P2Transform(p: c - rotate(q, sim.localCenter), q: q)
            let d = shapeDistance(s, xf, other, oxf).distance - rA - rB
            if d <= target + tolerance {
                if iter == 0 { return 1 }
                return t
            }
            t += (d - target) / bound
            if t >= tMax { return 1 }
        }
        return t
    }

    func sleepIslands(_ dt: Float) {
        let n = sims.count
        islandParent.resize(n, -1)
        islandMin.removeAll()
        islandMin.resize(n, Float.infinity)
        islandAwake.removeAll()
        islandAwake.resize(n, 0)
        let st = states
        let sm = sims
        let parent = islandParent
        for i in 0..<n {
            let mask = BodyFlags.alive | BodyFlags.dynamic
            parent[i] = st[i].flags & mask == mask ? Int32(i) : -1
        }
        @inline(__always) func find(_ x: Int32) -> Int32 {
            var r = parent[x]
            if r == x { return x }
            while parent[r] != r { r = parent[r] }
            var y = x
            while parent[Int(y)] != r {
                let next = parent[Int(y)]
                parent[Int(y)] = r
                y = next
            }
            return r
        }
        @inline(__always) func union(_ a: Int32, _ b: Int32) {
            let ra = find(a), rb = find(b)
            if ra != rb {
                if ra < rb { parent[Int(rb)] = ra } else { parent[Int(ra)] = rb }
            }
        }
        @inline(__always) func connect(_ a: Int32, _ b: Int32) {
            let fa = st[Int(a)].flags, fb = st[Int(b)].flags
            if fa & BodyFlags.dynamic != 0 && fb & BodyFlags.dynamic != 0 {
                union(a, b)
            } else if fa & BodyFlags.kinematic != 0 && fb & BodyFlags.dynamic != 0 {
                if lengthSquared(st[Int(a)].v) > 0 || st[Int(a)].w != 0 { sm[Int(b)].sleepTime = 0 }
            } else if fb & BodyFlags.kinematic != 0 && fa & BodyFlags.dynamic != 0 {
                if lengthSquared(st[Int(b)].v) > 0 || st[Int(b)].w != 0 { sm[Int(a)].sleepTime = 0 }
            }
        }
        for i in 0..<contacts.count {
            let c = contacts[i]
            guard c.flags & (ContactFlags.touching | ContactFlags.sensor) == ContactFlags.touching else { continue }
            connect(c.bodyA, c.bodyB)
        }
        for j in 0..<joints.count {
            let jt = joints[j]
            guard jt.alive else { continue }
            connect(jt.bodyA, jt.bodyB)
            if jt.type == .mouse || jt.type == .motor, jt.bodyB >= 0 { sm[Int(jt.bodyB)].sleepTime = 0 }
        }
        for i in 0..<n where parent[i] >= 0 {
            let r = Int(find(Int32(i)))
            if st[i].flags & BodyFlags.awake != 0 {
                islandAwake[r] = 1
                islandMin[r] = min(islandMin[r], sm[i].sleepTime)
            }
        }
        let timeToSleep = def.timeToSleep
        var awakeCount = 0
        for i in 0..<n {
            let f = st[i].flags
            if f & BodyFlags.alive == 0 { continue }
            if f & BodyFlags.kinematic != 0 {
                if f & BodyFlags.awake != 0 {
                    if sm[i].sleepTime >= timeToSleep { sleep(Int32(i)) } else { awakeCount += 1 }
                }
                continue
            }
            guard parent[i] >= 0 else { continue }
            let r = Int(find(Int32(i)))
            guard islandAwake[r] != 0 else { continue }
            if islandMin[r] >= timeToSleep {
                st[i].flags &= ~BodyFlags.awake
                st[i].v = .zero
                st[i].w = 0
            } else {
                if f & BodyFlags.awake == 0 {
                    st[i].flags |= BodyFlags.awake
                    sm[i].sleepTime = 0
                }
                awakeCount += 1
            }
        }
        awakeBodyCount = awakeCount
    }

    public var isSleeping: Bool { awakeBodyCount == 0 && moveBuffer.count == 0 }

    // MARK: queries

    public func rayCastClosest(from p1: V2, to p2: V2, mask: UInt32 = 0xFFFF_FFFF) -> P2RayHit? {
        guard p2Valid(p1), p2Valid(p2) else { return nil }
        var best: P2RayHit?
        let visit: (Int32, Float) -> Float = { s, maxF in
            guard self.shapes[s].flags & ShapeFlags.sensor == 0, self.shapes[s].category & mask != 0 else { return -1 }
            guard let hit = self.rayCastShape(s, p1, p2, maxF) else { return -1 }
            best = hit
            return hit.fraction
        }
        var maxF: Float = 1
        staticTree.rayCast(from: p1, to: p2, maxFraction: maxF) { s, m in visit(s, m) }
        if let b = best { maxF = b.fraction }
        dynamicTree.rayCast(from: p1, to: p2, maxFraction: maxF) { s, m in visit(s, m) }
        return best
    }

    func rayCastShape(_ s: Int32, _ p1: V2, _ p2: V2, _ maxF: Float) -> P2RayHit? {
        let sh = shapes[s]
        let xf = sims[sh.body].transform
        let a = xf.invApply(p1), b = xf.invApply(p2)
        let d = b - a
        let v = polygons[Int(s)].v, nrm = polygons[Int(s)].n
        let r = sh.radius
        if sh.count > 1 && r > 0 {
            let c = Int(sh.count)
            var inside = c > 2
            for i in 0..<c {
                let edge = v[(i + 1) % c] - v[i]
                let toStart = a - v[i]
                if dot(nrm[i], toStart) > 0 { inside = false }
                let offset = toStart - max(0, min(1, dot(toStart, edge) / dot(edge, edge))) * edge
                if dot(offset, offset) < r * r { return nil }
            }
            if inside { return nil }
        }
        var bestT = maxF
        var bestN = V2.zero
        var hit = false
        @inline(__always) func circle(_ c: V2, _ radius: Float) {
            let m = a - c
            let bq = dot(m, d)
            let cq = dot(m, m) - radius * radius
            let dd = dot(d, d)
            guard dd > 0 else { return }
            let disc = bq * bq - dd * cq
            guard disc >= 0 else { return }
            let t = (-bq - disc.squareRoot()) / dd
            if t >= 0 && t < bestT {
                bestT = t
                bestN = normalize(a + t * d - c)
                hit = true
            }
        }
        if sh.count == 1 {
            circle(v[0], r)
        } else if r == 0 && sh.count >= 3 {
            var lower = -Float.infinity, upper = maxF
            var index = -1
            for i in 0..<Int(sh.count) {
                let num = dot(nrm[i], v[i] - a)
                let den = dot(nrm[i], d)
                if den == 0 {
                    if num < 0 { return nil }
                } else if den < 0 && num < lower * den {
                    lower = num / den
                    index = i
                } else if den > 0 && num < upper * den {
                    upper = num / den
                }
                if upper < lower { return nil }
            }
            if lower >= 0 && upper > 0 && lower < bestT {
                bestT = lower
                bestN = nrm[index]
                hit = true
            }
        } else {
            let c = Int(sh.count)
            for i in 0..<c { circle(v[i], r) }
            let edges = c == 2 ? 2 : c
            for i in 0..<edges {
                let n = nrm[i]
                let e1 = v[i] + r * n, e2 = v[(i + 1) % c] + r * n
                let den = dot(n, d)
                guard den < 0 else { continue }
                let t = dot(n, e1 - a) / den
                guard t >= 0 && t < bestT else { continue }
                let p = a + t * d
                let ed = e2 - e1
                let u = dot(p - e1, ed)
                if u >= 0 && u <= dot(ed, ed) {
                    bestT = t
                    bestN = n
                    hit = true
                }
            }
        }
        guard hit else { return nil }
        return P2RayHit(shape: s, body: sh.body, point: p1 + bestT * (p2 - p1), normal: rotate(xf.q, bestN), fraction: bestT)
    }

    public func queryPoint(_ p: V2, mask: UInt32 = 0xFFFF_FFFF) -> Int32? {
        guard p2Valid(p) else { return nil }
        queryResults.removeAll()
        let box = P2AABB(lower: p, upper: p)
        dynamicTree.query(box, into: &queryResults)
        staticTree.query(box, into: &queryResults)
        var best: Int32?
        for k in 0..<queryResults.count {
            let s = queryResults[k]
            guard shapes[s].category & mask != 0 else { continue }
            let sh = shapes[s]
            let xf = sims[sh.body].transform
            var pt = P2Vertices()
            pt[0] = p
            let d = P2Distance.distance(worldPoly(s, xf), Int(sh.count), pt, 1)
            if d.distance <= sh.radius {
                if best == nil || sims[sh.body].type == .dynamic { best = sh.body }
            }
        }
        return best
    }

    func castHit(_ cast: P2ShapeCast, against shape: Int32, limit: Float) -> (fraction: Float, normal: V2)? {
        cast.hit(polygons[Int(shape)], at: sims[shapes[shape].body].transform, limit: limit)
    }

    public func shapeCast(_ geometry: P2Geometry, from xf: P2Transform, translation: V2, mask: UInt32 = 0xFFFF_FFFF) -> (body: Int32, fraction: Float)? {
        guard p2Valid(xf.p), p2Valid(xf.q), p2Valid(translation), let hull = P2GeometryBuilder.hull(geometry) else { return nil }
        guard lengthSquared(translation) > 0 else { return nil }
        var vertices = P2Vertices()
        var lo = V2(Float.infinity, Float.infinity), hi = -lo
        for i in hull.points.indices {
            let vertex = rotate(xf.q, hull.points[i])
            vertices[i] = vertex
            lo = vmin(lo, vertex)
            hi = vmax(hi, vertex)
        }
        let cast = P2ShapeCast(vertices, count: hull.points.count, radius: hull.radius, from: xf.p, translation: translation)
        let box = P2AABB(lower: xf.p + lo + vmin(.zero, translation), upper: xf.p + hi + vmax(.zero, translation)).inflated(hull.radius)
        queryResults.removeAll()
        staticTree.query(box, into: &queryResults)
        dynamicTree.query(box, into: &queryResults)
        var best: (Int32, Float)?
        for k in 0..<queryResults.count {
            let s = queryResults[k]
            guard shapes[s].category & mask != 0, shapes[s].flags & ShapeFlags.sensor == 0 else { continue }
            let body = shapes[s].body
            if let hit = castHit(cast, against: s, limit: best?.1 ?? 1) {
                best = (body, hit.fraction)
                if hit.fraction == 0 { break }
            }
        }
        return best.map { (body: $0.0, fraction: $0.1) }
    }
}
