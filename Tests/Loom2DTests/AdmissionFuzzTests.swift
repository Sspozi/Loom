import XCTest
@testable import Loom2D
import LoomCompiler
import LoomCore
import LoomUI

struct P2FuzzRandom: RandomNumberGenerator {
    var state: UInt64

    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x2545_F491_4F6C_DD1D }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound) + 1
        return range.lowerBound + Int(next() % span)
    }

    mutating func chance(_ percent: Int) -> Bool { int(0...99) < percent }

    static let extremes: [Float] = [0, -0.0, 1, -1, 0.5, 1e-7, -1e-7, 1e-30, .leastNonzeroMagnitude, .leastNormalMagnitude,
                                    1e6, -1e6, 1e12, -1e12, 1.1e12, 1e13, -1e20, 1e30, .greatestFiniteMagnitude,
                                    -.greatestFiniteMagnitude, .infinity, -.infinity, .nan, -.nan, .signalingNaN]
    static let doubles: [Double] = [0, -0.0, 1, -1, 0.5, 1e-300, 1e6, -1e6, 1e9, 1e12, 1e18, 9.3e18, -9.3e18, 1e300, -1e300,
                                    .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .infinity, -.infinity, .nan]

    mutating func float() -> Float {
        if chance(70) { return Float(Double(next() % 40_001) / 1000 - 20) }
        return P2FuzzRandom.extremes[int(0...(P2FuzzRandom.extremes.count - 1))]
    }

    mutating func double() -> Double {
        if chance(60) { return Double(next() % 1_000_001) / 1000 - 500 }
        return P2FuzzRandom.doubles[int(0...(P2FuzzRandom.doubles.count - 1))]
    }

    mutating func positive() -> Float { chance(80) ? Float(Double(next() % 5000 + 1) / 1000) : float() }

    mutating func vector() -> V2 { chance(85) ? V2(float(), float()) : V2(repeating: float()) }

    mutating func smallVector() -> V2 { chance(90) ? V2(Float(int(-50...50)) / 10, Float(int(-50...50)) / 10) : vector() }

    mutating func id(_ count: Int) -> Int32 {
        switch int(0...9) {
        case 0: return -1
        case 1: return Int32.max
        case 2: return Int32.min
        case 3: return Int32(clamping: count + int(0...3))
        default: return Int32(clamping: int(0...max(0, count + 1)))
        }
    }

    mutating func value(names: [String]) -> Value {
        switch int(0...9) {
        case 0...4: return .double(double())
        case 5: return .int(Int(truncatingIfNeeded: next()))
        case 6: return .string(names.isEmpty || chance(20) ? "missing" : names[int(0...(names.count - 1))])
        case 7: return .list((0..<int(0...4)).map { _ in .double(double()) })
        case 8: return .bool(chance(50))
        default: return .null
        }
    }
}

final class Physics2DAdmissionFuzzTests: XCTestCase {
    static let worlds = 2500
    static let operations = 160

    override func setUp() {
        Loom2D.install()
    }

    func randomGeometry(_ r: inout P2FuzzRandom) -> P2Geometry {
        switch r.int(0...4) {
        case 0: return .circle(center: r.smallVector(), radius: r.positive())
        case 1: return .capsule(r.smallVector(), r.smallVector(), radius: r.positive())
        case 2: return .box(halfWidth: r.positive(), halfHeight: r.positive(), center: r.smallVector(), angle: r.float(), radius: r.chance(80) ? 0 : r.float())
        case 3:
            let n = r.chance(90) ? r.int(0...12) : r.int(0...400)
            return .polygon((0..<n).map { _ in r.smallVector() }, radius: r.chance(80) ? 0 : r.float())
        default: return .segment(r.smallVector(), r.chance(80) ? r.smallVector() : r.vector())
        }
    }

    func randomJoint(_ r: inout P2FuzzRandom, bodies: Int) -> P2JointDef {
        let types: [P2JointType] = [.distance, .revolute, .weld, .mouse, .motor, .prismatic, .wheel]
        var d = P2JointDef(type: types[r.int(0...(types.count - 1))], bodyA: r.id(bodies), bodyB: r.id(bodies))
        if r.chance(30) { d.localAnchorA = r.vector() }
        if r.chance(30) { d.localAnchorB = r.vector() }
        if r.chance(20) { d.localAxisA = r.vector() }
        if r.chance(20) { d.target = r.vector() }
        d.referenceAngle = r.chance(80) ? 0 : r.float()
        d.length = r.float()
        d.minLength = r.float()
        if r.chance(30) { d.maxLength = r.float() }
        d.hertz = r.float()
        d.dampingRatio = r.float()
        d.enableLimit = r.chance(30)
        d.lower = r.float()
        d.upper = r.float()
        d.enableMotor = r.chance(30)
        d.motorSpeed = r.float()
        d.maxMotorTorque = r.float()
        d.maxForce = r.float()
        d.maxTorque = r.float()
        d.enableSpring = r.chance(30)
        return d
    }

    func testRandomWorldOperationsStayInBounds() {
        var cases = 0
        var created = 0
        for seed in 0..<Self.worlds {
            var r = P2FuzzRandom(UInt64(seed) &+ 77)
            var def = P2WorldDef(gravity: r.chance(80) ? V2(0, -10) : r.vector())
            if r.chance(20) { def.workers = r.int(-4...1_000_000) }
            if r.chance(20) { def.maxBodies = r.int(-4...(1 << 22)) }
            if r.chance(20) { def.maxLinearSpeed = r.float() }
            if r.chance(20) { def.contactHertz = r.float() }
            let w = P2World(def)
            XCTAssertTrue((1...p2MaxWorkers).contains(w.def.workers))
            var bodies = 0
            var shapes: [Int32] = []
            var joints: [Int32] = []
            for _ in 0..<Self.operations {
                cases += 1
                switch r.int(0...25) {
                case 0...4:
                    let type: P2BodyType = [.dynamic, .dynamic, .static, .kinematic][r.int(0...3)]
                    var d = P2BodyDef(type: type, position: r.chance(90) ? r.smallVector() : r.vector(), angle: r.chance(80) ? 0 : r.float())
                    if r.chance(20) { d.linearVelocity = r.vector() }
                    if r.chance(20) { d.angularVelocity = r.float() }
                    if r.chance(10) { d.gravityScale = r.float() }
                    d.bullet = r.chance(10)
                    let b = w.createBody(d)
                    if b >= 0 {
                        bodies = max(bodies, Int(b) + 1)
                        created += 1
                        XCTAssertTrue(p2Valid(w.position(b)))
                    } else {
                        XCTAssertEqual(b, -1)
                    }
                case 5...8:
                    var sd = P2ShapeDef(density: r.positive(), friction: r.positive(), restitution: r.chance(80) ? 0 : r.float())
                    sd.sensor = r.chance(10)
                    sd.oneWay = r.chance(10)
                    if r.chance(10) { sd.rollingResistance = r.float() }
                    let s = w.addShape(r.id(bodies), randomGeometry(&r), sd)
                    if s >= 0 { shapes.append(s); XCTAssertTrue(w.isValid(w.shapeBody(s))) } else { XCTAssertEqual(s, -1) }
                case 9, 10:
                    let j = w.createJoint(randomJoint(&r, bodies: bodies))
                    if j >= 0 { joints.append(j) } else { XCTAssertEqual(j, -1) }
                case 11:
                    let j = r.chance(70) ? (joints.randomElement(using: &r) ?? -1) : r.id(joints.count)
                    _ = w.jointImpulse(j)
                    _ = w.jointReactionForce(j)
                    _ = w.jointType(j)
                    w.setMotorSpeed(j, r.float())
                    w.setJointTarget(j, r.vector())
                    w.setJointAnchorA(j, r.vector())
                    if r.chance(20) { w.destroyJoint(j) }
                case 12:
                    let b = r.id(bodies)
                    _ = w.bodyType(b)
                    _ = w.userData(b)
                    _ = w.transform(b)
                    _ = w.center(b)
                    _ = w.angle(b)
                    _ = w.mass(b)
                    _ = w.inertia(b)
                    _ = w.linearVelocity(b)
                    _ = w.angularVelocity(b)
                    _ = w.isAwake(b)
                    _ = w.shapeCount(b)
                    _ = w.interpolatedTransform(b, alpha: r.float())
                case 13:
                    let b = r.id(bodies)
                    w.setLinearVelocity(b, r.vector())
                    w.setAngularVelocity(b, r.float())
                    w.applyLinearImpulse(b, r.vector(), at: r.chance(50) ? r.vector() : nil)
                    w.applyAngularImpulse(b, r.float())
                case 14:
                    let b = r.id(bodies)
                    w.applyForce(b, r.vector(), at: r.chance(50) ? r.vector() : nil)
                    w.applyTorque(b, r.float())
                    w.setTransform(b, position: r.chance(80) ? r.smallVector() : r.vector(), angle: r.float())
                case 15:
                    let b = r.id(bodies)
                    if r.chance(50) { w.wake(b) } else { w.sleep(b) }
                    if r.chance(10) { w.destroyBody(b) }
                case 16:
                    let s = r.chance(70) ? (shapes.randomElement(using: &r) ?? -1) : r.id(shapes.count)
                    _ = w.shapeBody(s)
                    _ = w.shapeUserData(s)
                    _ = w.isSensor(s)
                    _ = w.contactImpulse(P2ContactEvent(shapeA: s, shapeB: r.id(shapes.count), bodyA: r.id(bodies), bodyB: r.id(bodies), point: r.vector(), speed: r.float()))
                case 17:
                    _ = w.rayCastClosest(from: r.chance(80) ? r.smallVector() : r.vector(), to: r.chance(80) ? r.smallVector() : r.vector(), mask: UInt32(truncatingIfNeeded: r.next()))
                    _ = w.queryPoint(r.chance(80) ? r.smallVector() : r.vector())
                case 18:
                    for b in w.region(r.vector(), r.vector(), limit: r.int(-3...200)) { XCTAssertTrue(w.isValid(b)) }
                case 19:
                    _ = w.shapeCast(randomGeometry(&r), from: P2Transform(p: r.smallVector(), q: r.chance(80) ? V2(1, 0) : r.vector()), translation: r.chance(80) ? r.smallVector() : r.vector())
                case 20:
                    _ = w.castBox(halfSize: r.chance(80) ? V2(r.positive(), r.positive()) : r.vector(), radius: r.chance(80) ? 0 : r.float(), from: r.smallVector(),
                                  translation: r.chance(80) ? r.smallVector() : r.vector(), ignore: r.id(bodies), category: 1, mask: .max, oneWay: r.chance(50))
                case 21:
                    w.visitContactImpulses { a, _, _ in
                        if r.chance(5) { w.destroyBody(a) }
                    }
                case 22:
                    if r.chance(30) { w.def.workers = r.int(-10...1_000_000) }
                    if r.chance(30) { w.gravity = r.vector() }
                    if r.chance(20) { w.def.maxBodies = r.int(-10...(1 << 22)) }
                    XCTAssertTrue((1...p2MaxWorkers).contains(w.def.workers))
                    XCTAssertTrue(p2Valid(w.gravity))
                default:
                    w.step(r.chance(85) ? 1 / 60 : r.float(), substeps: r.chance(90) ? 4 : r.int(-5...100))
                    for e in w.contactBeginEvents + w.contactEndEvents + w.sensorBeginEventsList + w.sensorEndEventsList {
                        _ = w.contactImpulse(e)
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(cases, 400_000)
        XCTAssertGreaterThan(created, 10_000)
    }

    func testRejectedAdmissionsReportAReason() {
        let w = P2World()
        XCTAssertEqual(w.createBody(P2BodyDef(position: V2(.nan, 0))), -1)
        XCTAssertNotNil(w.lastAdmissionError)
        let b = w.createBody(P2BodyDef())
        XCTAssertEqual(w.addShape(b, .polygon((0..<300).map { V2(Float($0), 0) }, radius: 0)), -1)
        XCTAssertEqual(w.addShape(b, .circle(center: V2(.infinity, 0), radius: 1)), -1)
        XCTAssertEqual(w.createJoint(P2JointDef(type: .distance, bodyA: b, bodyB: 99)), -1)
        XCTAssertEqual(w.shapeBody(Int32.max), -1)
        XCTAssertEqual(w.position(-1), .zero)
        w.def.workers = 1 << 30
        XCTAssertEqual(w.def.workers, p2MaxWorkers)
    }

    static let document = """
    import p2d
    state x = 100.0
    state y = 50.0
    state w = 40.0
    state h = 30.0
    state spin = 0.0
    state items = [0, 1, 2]
    state shown = true
    Physics(gravity: [0, 900]) {
        Rect().frame(width: 400, height: 20).offset(x: 0, y: 560).body(.static).id("floor")
        if shown {
            for item, i in items key i {
                Rect().frame(width: w, height: h).offset(x: x + item * 10, y: y).body(.dynamic, spin: spin).id("box\\(i)")
            }
        }
        Circle().frame(width: 30, height: 30).offset(x: 200, y: 100).body(.dynamic).id("ball")
    }.frame(width: 400, height: 600)
    """

    func arguments(_ r: inout P2FuzzRandom, _ names: [String]) -> [Value] {
        (0..<r.int(0...6)).map { i -> Value in
            if i == 0 && r.chance(70) { return .string(names[r.int(0...(names.count - 1))]) }
            return r.chance(70) ? .double(r.double()) : r.value(names: names)
        }
    }

    func testDocumentUpdatesAndCommandsWithExtremeValues() throws {
        let doc = try LoomCompiler.compile(Self.document)
        var r = P2FuzzRandom(2026)
        var cases = 0
        let names = ["floor", "ball", "box0", "box1", "box2", "box7"]
        let commands = ["p2d.body", "p2d.boxCast", "p2d.burst", "p2d.camera", "p2d.cameraShake", "p2d.confetti", "p2d.controller", "p2d.force",
                        "p2d.glide", "p2d.gravity", "p2d.input", "p2d.jump", "p2d.keys", "p2d.motor", "p2d.objects", "p2d.path", "p2d.place",
                        "p2d.play", "p2d.pointQuery", "p2d.positions", "p2d.push", "p2d.raycast", "p2d.regionQuery", "p2d.reset", "p2d.setTile",
                        "p2d.shake", "p2d.shapeCast", "p2d.spin", "p2d.tile", "p2d.time", "p2d.torque", "p2d.toss", "p2d.velocity", "p2d.wake", "p2d.angle"]
        for round in 0..<40 {
            let trust: LoomTrust = [.untrusted, .user, .app][round % 3]
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 600), trust: trust)
            v.updateNow()
            let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
            for _ in 0..<150 {
                cases += 1
                switch r.int(0...5) {
                case 0:
                    let key = ["x", "y", "w", "h", "spin"][r.int(0...4)]
                    v.runtime.set(key, .double(r.double()))
                    v.updateNow()
                case 1:
                    v.runtime.set("items", .list((0..<(r.chance(90) ? r.int(0...6) : r.int(0...300))).map { _ in .double(r.double()) }))
                    v.runtime.set("shown", .bool(r.chance(80)))
                    v.updateNow()
                case 2, 3:
                    p.perform(commands[r.int(0...(commands.count - 1))], arguments(&r, names))
                case 4:
                    _ = p.query(commands[r.int(0...(commands.count - 1))], arguments(&r, names))
                default:
                    p.tick(r.chance(90) ? 1 / 60 : r.double())
                }
            }
        }
        XCTAssertGreaterThanOrEqual(cases, 6000)
    }
}
