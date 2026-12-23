import Foundation

public enum P2JointType: UInt8 {
    case distance, revolute, weld, mouse, motor, prismatic, wheel
}

public struct P2JointDef {
    public var type: P2JointType
    public var bodyA: Int32
    public var bodyB: Int32
    public var localAnchorA: V2 = .zero
    public var localAnchorB: V2 = .zero
    public var referenceAngle: Float = 0
    public var collideConnected = false
    public var length: Float = 1
    public var minLength: Float = 0
    public var maxLength: Float = .greatestFiniteMagnitude
    public var enableSpring = false
    public var hertz: Float = 0
    public var dampingRatio: Float = 0
    public var enableLimit = false
    public var lower: Float = 0
    public var upper: Float = 0
    public var enableMotor = false
    public var motorSpeed: Float = 0
    public var maxMotorTorque: Float = 0
    public var maxForce: Float = 0
    public var maxTorque: Float = 0
    public var target: V2 = .zero
    public var linearOffset: V2 = .zero
    public var angularOffset: Float = 0
    public var linearHertz: Float = 0
    public var angularHertz: Float = 0
    public var localAxisA: V2 = V2(1, 0)
    public init(type: P2JointType, bodyA: Int32, bodyB: Int32) {
        self.type = type
        self.bodyA = bodyA
        self.bodyB = bodyB
    }
}

struct P2Joint {
    var type: P2JointType
    var alive: Bool
    var collideConnected: Bool
    var enableSpring: Bool
    var enableLimit: Bool
    var enableMotor: Bool
    var bodyA: Int32
    var bodyB: Int32
    var nextA: Int32
    var nextB: Int32
    var localA: V2
    var localB: V2
    var referenceAngle: Float
    var length: Float
    var minLength: Float
    var maxLength: Float
    var hertz: Float
    var dampingRatio: Float
    var lower: Float
    var upper: Float
    var motorSpeed: Float
    var maxMotorTorque: Float
    var maxForce: Float
    var maxTorque: Float
    var target: V2
    var linearOffset: V2
    var angularOffset: Float
    var linearHertz: Float
    var angularHertz: Float
    var localAxisA: V2
    var anchorA: V2 = .zero
    var anchorB: V2 = .zero
    var axisA: V2 = .zero
    var deltaCenter: V2 = .zero
    var deltaAngle: Float = 0
    var axialMass: Float = 0
    var mA: Float = 0
    var iA: Float = 0
    var mB: Float = 0
    var iB: Float = 0
    var linearImpulse: V2 = .zero
    var angularImpulse: Float = 0
    var springImpulse: Float = 0
    var motorImpulse: Float = 0
    var lowerImpulse: Float = 0
    var upperImpulse: Float = 0
    var softness = P2Softness.rigid
    var springSoftness = P2Softness.rigid
    var angularSoftness = P2Softness.rigid
    var h: Float = 0
}

@inline(__always) func solve22(_ k11: Float, _ k12: Float, _ k22: Float, _ b: V2) -> V2 {
    var det = k11 * k22 - k12 * k12
    if det != 0 { det = 1 / det }
    return V2(det * (k22 * b.x - k12 * b.y), det * (k11 * b.y - k12 * b.x))
}

extension P2World {
    var ground: Int32 {
        if let g = groundBodyIndex, isValid(g) { return g }
        let g = insertBody(P2BodyDef(type: .static), isGround: true)
        groundBodyIndex = g
        return g
    }

    @discardableResult
    public func createJoint(_ d: P2JointDef) -> Int32 {
        guard freeJoints.count > 0 || joints.count < p2MaxJoints,
              p2Valid(d.localAnchorA), p2Valid(d.localAnchorB), p2Valid(d.localAxisA),
              p2Valid(d.target), p2Valid(d.linearOffset), p2Valid(d.referenceAngle),
              p2Valid(d.length), p2Valid(d.minLength), d.maxLength == .greatestFiniteMagnitude || p2Valid(d.maxLength),
              p2Valid(d.hertz), p2Valid(d.dampingRatio), p2Valid(d.lower), p2Valid(d.upper),
              p2Valid(d.motorSpeed), p2Valid(d.maxMotorTorque), p2Valid(d.maxForce), p2Valid(d.maxTorque),
              p2Valid(d.angularOffset), p2Valid(d.linearHertz), p2Valid(d.angularHertz) else { return rejectAdmission("Invalid joint definition, body reference or joint limit reached") }
        let a = d.type == .mouse ? ground : d.bodyA
        let b = d.bodyB
        guard isValid(a), isValid(b), a != b, sims[a].type == .dynamic || sims[b].type == .dynamic else { return rejectAdmission("Invalid joint definition, body reference or joint limit reached") }
        let j = P2Joint(type: d.type, alive: true, collideConnected: d.collideConnected, enableSpring: d.enableSpring, enableLimit: d.enableLimit, enableMotor: d.enableMotor, bodyA: a, bodyB: b, nextA: sims[a].firstJoint, nextB: sims[b].firstJoint, localA: d.localAnchorA, localB: d.localAnchorB, referenceAngle: d.referenceAngle, length: max(d.length, p2LinearSlop), minLength: max(d.minLength, 0), maxLength: max(d.maxLength, d.minLength), hertz: max(0, d.hertz), dampingRatio: max(0, d.dampingRatio), lower: min(d.lower, d.upper), upper: max(d.lower, d.upper), motorSpeed: d.motorSpeed, maxMotorTorque: max(0, d.maxMotorTorque), maxForce: max(0, d.maxForce), maxTorque: max(0, d.maxTorque), target: d.target, linearOffset: d.linearOffset, angularOffset: d.angularOffset, linearHertz: max(0, d.linearHertz), angularHertz: max(0, d.angularHertz), localAxisA: normalize(d.localAxisA))
        let id: Int32
        if freeJoints.count > 0 {
            id = freeJoints[freeJoints.count - 1]
            freeJoints.removeLast()
            joints[id] = j
        } else {
            id = Int32(joints.count)
            joints.append(j)
        }
        sims[a].firstJoint = id
        sims[b].firstJoint = id
        if !d.collideConnected {
            var i = contacts.count - 1
            while i >= 0 {
                let c = contacts[i]
                if (c.bodyA == a && c.bodyB == b) || (c.bodyA == b && c.bodyB == a) { destroyContact(i, report: true) }
                i -= 1
            }
        }
        wake(a)
        wake(b)
        return id
    }

    private func unlink(_ body: Int32, _ joint: Int32) {
        var prev: Int32 = -1
        var j = sims[body].firstJoint
        while j != -1 {
            let next = joints[j].bodyA == body ? joints[j].nextA : joints[j].nextB
            if j == joint {
                if prev == -1 {
                    sims[body].firstJoint = next
                } else if joints[prev].bodyA == body {
                    joints[prev].nextA = next
                } else {
                    joints[prev].nextB = next
                }
                return
            }
            prev = j
            j = next
        }
    }

    public func destroyJoint(_ joint: Int32) {
        guard joint >= 0, Int(joint) < joints.count, joints[joint].alive else { return }
        let a = joints[joint].bodyA, b = joints[joint].bodyB
        unlink(a, joint)
        unlink(b, joint)
        joints[joint].alive = false
        freeJoints.append(joint)
        wake(a)
        wake(b)
        for s in [a, b] {
            var sh = sims[s].firstShape
            while sh != -1 { markMoved(sh); sh = shapes[sh].next }
        }
    }

    public func setJointTarget(_ joint: Int32, _ target: V2) {
        guard joint >= 0, Int(joint) < joints.count, joints[joint].alive, p2Valid(target) else { return }
        joints[joint].target = target
        wake(joints[joint].bodyB)
    }

    public func setJointAnchorA(_ joint: Int32, _ local: V2) {
        guard joint >= 0, Int(joint) < joints.count, joints[joint].alive, p2Valid(local), joints[joint].localA != local else { return }
        joints[joint].localA = local
        wake(joints[joint].bodyA)
        wake(joints[joint].bodyB)
    }

    public func isJointAlive(_ joint: Int32) -> Bool { joint >= 0 && Int(joint) < joints.count && joints[joint].alive }

    public var groundBody: Int32 { ground }

    public func jointType(_ joint: Int32) -> P2JointType? { isJointAlive(joint) ? joints[joint].type : nil }

    public func setMotorSpeed(_ joint: Int32, _ speed: Float) {
        guard joint >= 0, Int(joint) < joints.count, joints[joint].alive, p2Valid(speed) else { return }
        joints[joint].motorSpeed = speed
        wake(joints[joint].bodyA)
        wake(joints[joint].bodyB)
    }

    public var jointCount: Int {
        var n = 0
        for i in 0..<joints.count where joints[i].alive { n += 1 }
        return n
    }

    public func jointImpulse(_ id: Int32) -> Float {
        guard isJointAlive(id) else { return 0 }
        let joint = joints[id]
        return max(length(joint.linearImpulse), abs(joint.angularImpulse), abs(joint.motorImpulse),
                   abs(joint.springImpulse), abs(joint.lowerImpulse), abs(joint.upperImpulse))
    }

    public func jointReactionForce(_ joint: Int32) -> V2 {
        guard isJointAlive(joint), joints[joint].h > 0 else { return .zero }
        let j = joints[joint]
        let a = sims[j.bodyA], b = sims[j.bodyB]
        switch j.type {
        case .distance:
            let axis = normalize(b.transform.apply(j.localB) - a.transform.apply(j.localA))
            return (j.linearImpulse.x + j.springImpulse + j.lowerImpulse - j.upperImpulse) / j.h * axis
        case .prismatic, .wheel:
            let axis = rotate(a.q, j.localAxisA)
            let axial = j.springImpulse + (j.type == .prismatic ? j.motorImpulse : 0) + j.lowerImpulse - j.upperImpulse
            return (axial * axis + j.linearImpulse.x * leftPerp(axis)) / j.h
        case .revolute, .weld, .mouse, .motor:
            return j.linearImpulse / j.h
        }
    }

    func prepareJoints(dt: Float, h: Float, soft: P2Softness) {
        activeJoints.removeAll()
        guard joints.count > 0 else { return }
        let st = states
        let sm = sims
        for i in 0..<joints.count {
            guard joints[i].alive else { continue }
            let a = Int(joints[i].bodyA), b = Int(joints[i].bodyB)
            guard (st[a].flags | st[b].flags) & BodyFlags.awake != 0 else { continue }
            activeJoints.append(Int32(i))
            var j = joints[i]
            j.h = h
            j.mA = sm[a].invMass; j.iA = sm[a].invI
            j.mB = sm[b].invMass; j.iB = sm[b].invI
            let qA = sm[a].q, qB = sm[b].q
            j.anchorA = rotate(qA, j.localA - sm[a].localCenter)
            j.anchorB = rotate(qB, j.localB - sm[b].localCenter)
            j.axisA = rotate(qA, j.localAxisA)
            j.deltaCenter = sm[b].c - sm[a].c
            j.deltaAngle = relativeAngle(qB, qA) - j.referenceAngle
            j.deltaAngle = atan2(sin(j.deltaAngle), cos(j.deltaAngle))
            let k = j.iA + j.iB
            j.axialMass = k > 0 ? 1 / k : 0
            j.softness = soft
            j.springSoftness = P2Softness(hertz: j.hertz, zeta: j.dampingRatio, h: h)
            switch j.type {
            case .mouse:
                j.deltaCenter = sm[b].c - j.target
                j.springSoftness = P2Softness(hertz: j.hertz > 0 ? j.hertz : 5, zeta: j.dampingRatio > 0 ? j.dampingRatio : 0.7, h: h)
                j.angularSoftness = P2Softness(hertz: 0.5, zeta: 0.1, h: h)
            case .weld:
                j.springSoftness = j.linearHertz == 0 ? soft : P2Softness(hertz: j.linearHertz, zeta: j.dampingRatio, h: h)
                j.angularSoftness = j.angularHertz == 0 ? soft : P2Softness(hertz: j.angularHertz, zeta: j.dampingRatio, h: h)
            case .motor:
                j.angularSoftness = P2Softness(hertz: j.angularHertz > 0 ? j.angularHertz : 5, zeta: j.dampingRatio > 0 ? j.dampingRatio : 1, h: h)
                j.springSoftness = P2Softness(hertz: j.linearHertz > 0 ? j.linearHertz : 5, zeta: j.dampingRatio > 0 ? j.dampingRatio : 1, h: h)
            default:
                break
            }
            joints[i] = j
        }
    }

    func warmStartJoints() {
        let st = states
        for k in 0..<activeJoints.count {
            let i = Int(activeJoints[k])
            let j = joints[i]
            let a = Int(j.bodyA), b = Int(j.bodyB)
            let rA = rotate(st[a].dq, j.anchorA), rB = rotate(st[b].dq, j.anchorB)
            var P = j.linearImpulse
            var axialA: Float = 0, axialB: Float = 0
            switch j.type {
            case .revolute:
                let axial = j.motorImpulse + j.lowerImpulse - j.upperImpulse
                axialA = axial; axialB = axial
            case .distance:
                let d = st[b].dp - st[a].dp + j.deltaCenter + rB - rA
                let axis = normalize(d)
                P = (j.linearImpulse.x + j.springImpulse + j.lowerImpulse - j.upperImpulse) * axis
            case .weld, .motor, .mouse:
                axialA = j.angularImpulse; axialB = j.angularImpulse
            case .prismatic, .wheel:
                let axis = rotate(st[a].dq, j.axisA)
                let perp = leftPerp(axis)
                let d = st[b].dp - st[a].dp + j.deltaCenter + rB - rA
                let axialImpulse = j.springImpulse + j.motorImpulse * (j.type == .prismatic ? 1 : 0) + j.lowerImpulse - j.upperImpulse
                let perpImpulse = j.linearImpulse.x
                P = axialImpulse * axis + perpImpulse * perp
                let a1 = cross(d + rA, axis), a2 = cross(rB, axis)
                let s1 = cross(d + rA, perp), s2 = cross(rB, perp)
                let angular = j.type == .prismatic ? j.angularImpulse : j.motorImpulse
                axialA = axialImpulse * a1 + perpImpulse * s1 + angular
                axialB = axialImpulse * a2 + perpImpulse * s2 + angular
                st[a].v -= j.mA * P
                st[a].w -= j.iA * axialA
                st[b].v += j.mB * P
                st[b].w += j.iB * axialB
                continue
            }
            if j.type != .mouse {
                st[a].v -= j.mA * P
                st[a].w -= j.iA * (cross(rA, P) + axialA)
            }
            st[b].v += j.mB * P
            st[b].w += j.iB * (cross(rB, P) + axialB)
        }
    }

    func solveJoints(useBias: Bool) {
        guard activeJoints.count > 0 else { return }
        let states = self.states, rows = self.joints
        for k in 0..<activeJoints.count {
            let i = Int(activeJoints[k])
            switch rows[i].type {
            case .revolute: solveRevolute(i, useBias, states, rows)
            case .distance: solveDistance(i, useBias, states, rows)
            case .weld: solveWeld(i, useBias, states, rows)
            case .mouse: solveMouse(i, states, rows)
            case .motor: solveMotor(i, states, rows)
            case .prismatic, .wheel: solveAxis(i, useBias, states, rows)
            }
        }
    }

    func storeJointImpulses() {}

    @inline(__always) private func pointConstraint(_ j: inout P2Joint, _ vA: inout V2, _ wA: inout Float, _ vB: inout V2, _ wB: inout Float, _ rA: V2, _ rB: V2, _ dpA: V2, _ dpB: V2, _ soft: P2Softness, _ useBias: Bool) {
        let cdot = vB + cross(wB, rB) - vA - cross(wA, rA)
        var bias = V2.zero, massScale: Float = 1, impulseScale: Float = 0
        if useBias {
            let sep = dpB - dpA + rB - rA + j.deltaCenter
            bias = soft.biasRate * sep
            massScale = soft.massScale
            impulseScale = soft.impulseScale
        }
        let mA = j.mA, mB = j.mB, iA = j.iA, iB = j.iB
        let k11 = mA + mB + rA.y * rA.y * iA + rB.y * rB.y * iB
        let k12 = -rA.y * rA.x * iA - rB.y * rB.x * iB
        let k22 = mA + mB + rA.x * rA.x * iA + rB.x * rB.x * iB
        let b = solve22(k11, k12, k22, cdot + bias)
        let impulse = -massScale * b - impulseScale * j.linearImpulse
        j.linearImpulse += impulse
        vA -= mA * impulse
        wA -= iA * cross(rA, impulse)
        vB += mB * impulse
        wB += iB * cross(rB, impulse)
    }

    private func solveRevolute(_ i: Int, _ useBias: Bool, _ st: P2Buffer<P2BodyState>, _ joints: P2Buffer<P2Joint>) {
        var j = joints[i]
        let a = Int(j.bodyA), b = Int(j.bodyB)
        var vA = st[a].v, wA = st[a].w, vB = st[b].v, wB = st[b].w
        let fixedRotation = j.iA + j.iB == 0
        if j.enableMotor && !fixedRotation {
            let cdot = wB - wA - j.motorSpeed
            var impulse = -j.axialMass * cdot
            let old = j.motorImpulse
            let maxImpulse = j.h * j.maxMotorTorque
            j.motorImpulse = min(max(old + impulse, -maxImpulse), maxImpulse)
            impulse = j.motorImpulse - old
            wA -= j.iA * impulse
            wB += j.iB * impulse
        }
        if j.enableLimit && !fixedRotation {
            let jointAngle = j.deltaAngle + relativeAngle(st[b].dq, st[a].dq)
            do {
                let C = jointAngle - j.lower
                var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
                if C > 0 { bias = C / j.h } else if useBias { bias = j.softness.biasRate * C; massScale = j.softness.massScale; impulseScale = j.softness.impulseScale }
                let cdot = wB - wA
                var impulse = -j.axialMass * massScale * (cdot + bias) - impulseScale * j.lowerImpulse
                let newImpulse = max(j.lowerImpulse + impulse, 0)
                impulse = newImpulse - j.lowerImpulse
                j.lowerImpulse = newImpulse
                wA -= j.iA * impulse
                wB += j.iB * impulse
            }
            do {
                let C = j.upper - jointAngle
                var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
                if C > 0 { bias = C / j.h } else if useBias { bias = j.softness.biasRate * C; massScale = j.softness.massScale; impulseScale = j.softness.impulseScale }
                let cdot = wA - wB
                var impulse = -j.axialMass * massScale * (cdot + bias) - impulseScale * j.upperImpulse
                let newImpulse = max(j.upperImpulse + impulse, 0)
                impulse = newImpulse - j.upperImpulse
                j.upperImpulse = newImpulse
                wA += j.iA * impulse
                wB -= j.iB * impulse
            }
        }
        let rA = rotate(st[a].dq, j.anchorA), rB = rotate(st[b].dq, j.anchorB)
        pointConstraint(&j, &vA, &wA, &vB, &wB, rA, rB, st[a].dp, st[b].dp, j.softness, useBias)
        joints[i] = j
        st[a].v = vA; st[a].w = wA; st[b].v = vB; st[b].w = wB
    }

    private func solveWeld(_ i: Int, _ useBias: Bool, _ st: P2Buffer<P2BodyState>, _ joints: P2Buffer<P2Joint>) {
        var j = joints[i]
        let a = Int(j.bodyA), b = Int(j.bodyB)
        var vA = st[a].v, wA = st[a].w, vB = st[b].v, wB = st[b].w
        do {
            var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
            if useBias || j.angularHertz > 0 {
                let C = relativeAngle(st[b].dq, st[a].dq) + j.deltaAngle
                bias = j.angularSoftness.biasRate * C
                massScale = j.angularSoftness.massScale
                impulseScale = j.angularSoftness.impulseScale
            }
            let cdot = wB - wA
            let impulse = -j.axialMass * massScale * (cdot + bias) - impulseScale * j.angularImpulse
            j.angularImpulse += impulse
            wA -= j.iA * impulse
            wB += j.iB * impulse
        }
        let rA = rotate(st[a].dq, j.anchorA), rB = rotate(st[b].dq, j.anchorB)
        pointConstraint(&j, &vA, &wA, &vB, &wB, rA, rB, st[a].dp, st[b].dp, j.springSoftness, useBias || j.linearHertz > 0)
        joints[i] = j
        st[a].v = vA; st[a].w = wA; st[b].v = vB; st[b].w = wB
    }

    private func solveDistance(_ i: Int, _ useBias: Bool, _ st: P2Buffer<P2BodyState>, _ joints: P2Buffer<P2Joint>) {
        var j = joints[i]
        let a = Int(j.bodyA), b = Int(j.bodyB)
        var vA = st[a].v, wA = st[a].w, vB = st[b].v, wB = st[b].w
        let rA = rotate(st[a].dq, j.anchorA), rB = rotate(st[b].dq, j.anchorB)
        let d = st[b].dp - st[a].dp + j.deltaCenter + rB - rA
        let len = length(d)
        let axis = normalize(d)
        let crA = cross(rA, axis), crB = cross(rB, axis)
        let k = j.mA + j.mB + j.iA * crA * crA + j.iB * crB * crB
        let axialMass = k > 0 ? 1 / k : 0
        @inline(__always) func apply(_ impulse: Float) {
            let P = impulse * axis
            vA -= j.mA * P
            wA -= j.iA * cross(rA, P)
            vB += j.mB * P
            wB += j.iB * cross(rB, P)
        }
        if j.enableSpring && j.minLength < j.maxLength {
            if j.hertz > 0 {
                let cdot = dot(axis, vB + cross(wB, rB) - vA - cross(wA, rA))
                let C = len - j.length
                let s = j.springSoftness
                let impulse = -s.massScale * axialMass * (cdot + s.biasRate * C) - s.impulseScale * j.springImpulse
                j.springImpulse += impulse
                apply(impulse)
            }
            if j.minLength > 0 || j.enableLimit {
                let C = len - j.minLength
                var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
                if C > 0 { bias = C / j.h } else if useBias { bias = j.softness.biasRate * C; massScale = j.softness.massScale; impulseScale = j.softness.impulseScale }
                let cdot = dot(axis, vB + cross(wB, rB) - vA - cross(wA, rA))
                var impulse = -massScale * axialMass * (cdot + bias) - impulseScale * j.lowerImpulse
                let newImpulse = max(0, j.lowerImpulse + impulse)
                impulse = newImpulse - j.lowerImpulse
                j.lowerImpulse = newImpulse
                apply(impulse)
            }
            if j.maxLength < .greatestFiniteMagnitude {
                let C = j.maxLength - len
                var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
                if C > 0 { bias = C / j.h } else if useBias { bias = j.softness.biasRate * C; massScale = j.softness.massScale; impulseScale = j.softness.impulseScale }
                let cdot = -dot(axis, vB + cross(wB, rB) - vA - cross(wA, rA))
                var impulse = -massScale * axialMass * (cdot + bias) - impulseScale * j.upperImpulse
                let newImpulse = max(0, j.upperImpulse + impulse)
                impulse = newImpulse - j.upperImpulse
                j.upperImpulse = newImpulse
                apply(-impulse)
            }
        } else {
            let C = len - j.length
            var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
            if useBias { bias = j.softness.biasRate * C; massScale = j.softness.massScale; impulseScale = j.softness.impulseScale }
            let cdot = dot(axis, vB + cross(wB, rB) - vA - cross(wA, rA))
            let impulse = -massScale * axialMass * (cdot + bias) - impulseScale * j.linearImpulse.x
            j.linearImpulse.x += impulse
            apply(impulse)
        }
        joints[i] = j
        st[a].v = vA; st[a].w = wA; st[b].v = vB; st[b].w = wB
    }

    private func solveMouse(_ i: Int, _ st: P2Buffer<P2BodyState>, _ joints: P2Buffer<P2Joint>) {
        var j = joints[i]
        let b = Int(j.bodyB)
        var vB = st[b].v, wB = st[b].w
        let maxImpulse = j.maxForce * j.h
        if j.iB > 0 {
            let s = j.angularSoftness
            var impulse = s.massScale * (-wB / j.iB) - s.impulseScale * j.angularImpulse
            let old = j.angularImpulse
            j.angularImpulse = min(max(old + impulse, -maxImpulse), maxImpulse)
            impulse = j.angularImpulse - old
            wB += j.iB * impulse
        }
        let rB = rotate(st[b].dq, j.anchorB)
        let cdot = vB + cross(wB, rB)
        let sep = st[b].dp + rB + j.deltaCenter
        let s = j.springSoftness
        let bias = s.biasRate * sep
        let mB = j.mB, iB = j.iB
        let k11 = mB + iB * rB.y * rB.y
        let k12 = -iB * rB.x * rB.y
        let k22 = mB + iB * rB.x * rB.x
        let bb = solve22(k11, k12, k22, cdot + bias)
        var impulse = -s.massScale * bb - s.impulseScale * j.linearImpulse
        let old = j.linearImpulse
        j.linearImpulse += impulse
        let l = length(j.linearImpulse)
        if l > maxImpulse && l > 0 { j.linearImpulse *= maxImpulse / l }
        impulse = j.linearImpulse - old
        vB += mB * impulse
        wB += iB * cross(rB, impulse)
        joints[i] = j
        st[b].v = vB; st[b].w = wB
    }

    private func solveMotor(_ i: Int, _ st: P2Buffer<P2BodyState>, _ joints: P2Buffer<P2Joint>) {
        var j = joints[i]
        let a = Int(j.bodyA), b = Int(j.bodyB)
        var vA = st[a].v, wA = st[a].w, vB = st[b].v, wB = st[b].w
        do {
            let C = relativeAngle(st[b].dq, st[a].dq) + j.deltaAngle - j.angularOffset
            let s = j.angularSoftness
            let cdot = wB - wA
            var impulse = -j.axialMass * s.massScale * (cdot + s.biasRate * C) - s.impulseScale * j.angularImpulse
            let old = j.angularImpulse
            let maxImpulse = j.maxTorque * j.h
            j.angularImpulse = min(max(old + impulse, -maxImpulse), maxImpulse)
            impulse = j.angularImpulse - old
            wA -= j.iA * impulse
            wB += j.iB * impulse
        }
        do {
            let rA = rotate(st[a].dq, j.anchorA), rB = rotate(st[b].dq, j.anchorB)
            let sep = st[b].dp - st[a].dp + rB - rA + j.deltaCenter - rotate(st[a].dq, j.linearOffset)
            let s = j.springSoftness
            let cdot = vB + cross(wB, rB) - vA - cross(wA, rA)
            let mA = j.mA, mB = j.mB, iA = j.iA, iB = j.iB
            let k11 = mA + mB + rA.y * rA.y * iA + rB.y * rB.y * iB
            let k12 = -rA.y * rA.x * iA - rB.y * rB.x * iB
            let k22 = mA + mB + rA.x * rA.x * iA + rB.x * rB.x * iB
            let bb = solve22(k11, k12, k22, cdot + s.biasRate * sep)
            var impulse = -s.massScale * bb - s.impulseScale * j.linearImpulse
            let old = j.linearImpulse
            j.linearImpulse += impulse
            let maxImpulse = j.maxForce * j.h
            let l = length(j.linearImpulse)
            if l > maxImpulse && l > 0 { j.linearImpulse *= maxImpulse / l }
            impulse = j.linearImpulse - old
            vA -= mA * impulse
            wA -= iA * cross(rA, impulse)
            vB += mB * impulse
            wB += iB * cross(rB, impulse)
        }
        joints[i] = j
        st[a].v = vA; st[a].w = wA; st[b].v = vB; st[b].w = wB
    }

    private func solveAxis(_ i: Int, _ useBias: Bool, _ st: P2Buffer<P2BodyState>, _ joints: P2Buffer<P2Joint>) {
        var j = joints[i]
        let a = Int(j.bodyA), b = Int(j.bodyB)
        var vA = st[a].v, wA = st[a].w, vB = st[b].v, wB = st[b].w
        let mA = j.mA, mB = j.mB, iA = j.iA, iB = j.iB
        let rA = rotate(st[a].dq, j.anchorA), rB = rotate(st[b].dq, j.anchorB)
        let d = st[b].dp - st[a].dp + j.deltaCenter + rB - rA
        let axis = rotate(st[a].dq, j.axisA)
        let translation = dot(axis, d)
        let a1 = cross(d + rA, axis), a2 = cross(rB, axis)
        let kAxial = mA + mB + iA * a1 * a1 + iB * a2 * a2
        let axialMass = kAxial > 0 ? 1 / kAxial : 0
        @inline(__always) func applyAxial(_ impulse: Float) {
            let P = impulse * axis
            vA -= mA * P
            wA -= iA * impulse * a1
            vB += mB * P
            wB += iB * impulse * a2
        }
        if j.enableSpring && j.hertz > 0 {
            let C = translation
            let s = j.springSoftness
            let cdot = dot(axis, vB - vA) + a2 * wB - a1 * wA
            let impulse = -axialMass * s.massScale * (cdot + s.biasRate * C) - s.impulseScale * j.springImpulse
            j.springImpulse += impulse
            applyAxial(impulse)
        }
        if j.enableMotor {
            if j.type == .prismatic {
                let cdot = dot(axis, vB - vA) + a2 * wB - a1 * wA
                var impulse = axialMass * (j.motorSpeed - cdot)
                let old = j.motorImpulse
                let maxImpulse = j.maxMotorTorque * j.h
                j.motorImpulse = min(max(old + impulse, -maxImpulse), maxImpulse)
                impulse = j.motorImpulse - old
                applyAxial(impulse)
            } else {
                let cdot = wB - wA - j.motorSpeed
                var impulse = -j.axialMass * cdot
                let old = j.motorImpulse
                let maxImpulse = j.maxMotorTorque * j.h
                j.motorImpulse = min(max(old + impulse, -maxImpulse), maxImpulse)
                impulse = j.motorImpulse - old
                wA -= iA * impulse
                wB += iB * impulse
            }
        }
        if j.enableLimit {
            do {
                let C = translation - j.lower
                var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
                if C > 0 { bias = C / j.h } else if useBias { bias = j.softness.biasRate * C; massScale = j.softness.massScale; impulseScale = j.softness.impulseScale }
                let cdot = dot(axis, vB - vA) + a2 * wB - a1 * wA
                var impulse = -axialMass * massScale * (cdot + bias) - impulseScale * j.lowerImpulse
                let newImpulse = max(j.lowerImpulse + impulse, 0)
                impulse = newImpulse - j.lowerImpulse
                j.lowerImpulse = newImpulse
                applyAxial(impulse)
            }
            do {
                let C = j.upper - translation
                var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
                if C > 0 { bias = C / j.h } else if useBias { bias = j.softness.biasRate * C; massScale = j.softness.massScale; impulseScale = j.softness.impulseScale }
                let cdot = dot(axis, vA - vB) + a1 * wA - a2 * wB
                var impulse = -axialMass * massScale * (cdot + bias) - impulseScale * j.upperImpulse
                let newImpulse = max(j.upperImpulse + impulse, 0)
                impulse = newImpulse - j.upperImpulse
                j.upperImpulse = newImpulse
                applyAxial(-impulse)
            }
        }
        let perp = leftPerp(axis)
        let s1 = cross(d + rA, perp), s2 = cross(rB, perp)
        if j.type == .prismatic {
            let cdot = V2(dot(perp, vB - vA) + s2 * wB - s1 * wA, wB - wA)
            var bias = V2.zero, massScale: Float = 1, impulseScale: Float = 0
            if useBias {
                let C = V2(dot(perp, d), relativeAngle(st[b].dq, st[a].dq) + j.deltaAngle)
                bias = j.softness.biasRate * C
                massScale = j.softness.massScale
                impulseScale = j.softness.impulseScale
            }
            let k11 = mA + mB + iA * s1 * s1 + iB * s2 * s2
            let k12 = iA * s1 + iB * s2
            var k22 = iA + iB
            if k22 == 0 { k22 = 1 }
            let bb = solve22(k11, k12, k22, cdot + bias)
            let old = V2(j.linearImpulse.x, j.angularImpulse)
            let impulse = -massScale * bb - impulseScale * old
            j.linearImpulse.x += impulse.x
            j.angularImpulse += impulse.y
            let P = impulse.x * perp
            let LA = impulse.x * s1 + impulse.y
            let LB = impulse.x * s2 + impulse.y
            vA -= mA * P
            wA -= iA * LA
            vB += mB * P
            wB += iB * LB
        } else {
            let kPerp = mA + mB + iA * s1 * s1 + iB * s2 * s2
            let perpMass = kPerp > 0 ? 1 / kPerp : 0
            var bias: Float = 0, massScale: Float = 1, impulseScale: Float = 0
            if useBias {
                bias = j.softness.biasRate * dot(perp, d)
                massScale = j.softness.massScale
                impulseScale = j.softness.impulseScale
            }
            let cdot = dot(perp, vB - vA) + s2 * wB - s1 * wA
            let impulse = -massScale * perpMass * (cdot + bias) - impulseScale * j.linearImpulse.x
            j.linearImpulse.x += impulse
            let P = impulse * perp
            vA -= mA * P
            wA -= iA * impulse * s1
            vB += mB * P
            wB += iB * impulse * s2
        }
        joints[i] = j
        st[a].v = vA; st[a].w = wA; st[b].v = vB; st[b].w = wB
    }
}
