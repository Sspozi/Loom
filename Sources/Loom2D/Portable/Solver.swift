import Foundation


typealias FW = SIMD4<Float>
typealias IW = SIMD4<Int32>
let p2Lanes = 4
let p2ColorCount = 24
let p2DynamicColorCount = 20
let p2OverflowColor = p2ColorCount
let p2Uncolored: UInt8 = 0xFF

struct P2PointW {
    var ax = FW(), ay = FW(), bx = FW(), by = FW()
    var base = FW(), relV = FW(), nImp = FW(), tImp = FW(), maxN = FW(), nMass = FW(), tMass = FW()
}

struct BundleFlags {
    static let rolling: UInt32 = 1
    static let restitution: UInt32 = 2
    static let twoPoints: UInt32 = 4
}

struct P2Bundle {
    var a = IW(), b = IW()
    var contact = IW(repeating: -1)
    var writeA: UInt32 = 0
    var writeB: UInt32 = 0
    var flags: UInt32 = 0
    var point: Int32 = 0
    var nx = FW(), ny = FW()
    var friction = FW(), restitution = FW()
    var rollRes = FW(), rollMass = FW(), rollImp = FW()
    var mA = FW(), iA = FW(), mB = FW(), iB = FW()
    var biasRate = FW(), massScale = FW(), impulseScale = FW()
}

@inline(__always) func transpose(_ r0: FW, _ r1: FW, _ r2: FW, _ r3: FW) -> (FW, FW, FW, FW) {
    let t0 = FW(lowHalf: r0.lowHalf, highHalf: r1.lowHalf)
    let t1 = FW(lowHalf: r2.lowHalf, highHalf: r3.lowHalf)
    let t2 = FW(lowHalf: r0.highHalf, highHalf: r1.highHalf)
    let t3 = FW(lowHalf: r2.highHalf, highHalf: r3.highHalf)
    return (FW(lowHalf: t0.evenHalf, highHalf: t1.evenHalf), FW(lowHalf: t0.oddHalf, highHalf: t1.oddHalf),
            FW(lowHalf: t2.evenHalf, highHalf: t3.evenHalf), FW(lowHalf: t2.oddHalf, highHalf: t3.oddHalf))
}

struct P2VelW {
    var vx: FW
    var vy: FW
    var w: FW
    var flags: FW
}

struct P2DeltaW {
    var dpx: FW, dpy: FW, dqc: FW, dqs: FW
}

@inline(__always) func gatherVelocities(_ st: P2Buffer<P2BodyState>, _ i: IW) -> P2VelW {
    let (vx, vy, w, flags) = transpose(st[i[0]].velocity, st[i[1]].velocity, st[i[2]].velocity, st[i[3]].velocity)
    return P2VelW(vx: vx, vy: vy, w: w, flags: flags)
}

@inline(__always) func gatherDeltas(_ st: P2Buffer<P2BodyState>, _ i: IW) -> P2DeltaW {
    let (dpx, dpy, dqc, dqs) = transpose(st[i[0]].delta, st[i[1]].delta, st[i[2]].delta, st[i[3]].delta)
    return P2DeltaW(dpx: dpx, dpy: dpy, dqc: dqc, dqs: dqs)
}

@inline(__always) func scatterVelocities(_ st: P2Buffer<P2BodyState>, _ i: IW, _ mask: UInt32, _ v: P2VelW) {
    let (r0, r1, r2, r3) = transpose(v.vx, v.vy, v.w, v.flags)
    if mask & 1 != 0 { st[i[0]].velocity = r0 }
    if mask & 2 != 0 { st[i[1]].velocity = r1 }
    if mask & 4 != 0 { st[i[2]].velocity = r2 }
    if mask & 8 != 0 { st[i[3]].velocity = r3 }
}

@inline(__always) func clampW(_ x: FW, _ lo: FW, _ hi: FW) -> FW { vmin(vmax(x, lo), hi) }

struct P2Masses {
    var mA: FW, iA: FW, mB: FW, iB: FW
}

@inline(__always) func applyImpulse(_ A: inout P2VelW, _ B: inout P2VelW, _ p: P2PointW, _ px: FW, _ py: FW, _ m: P2Masses) {
    A.vx = nmad(m.mA, px, A.vx)
    A.vy = nmad(m.mA, py, A.vy)
    A.w = nmad(m.iA, nmad(p.ay, px, p.ax * py), A.w)
    B.vx = mad(m.mB, px, B.vx)
    B.vy = mad(m.mB, py, B.vy)
    B.w = mad(m.iB, nmad(p.by, px, p.bx * py), B.w)
}

@inline(__always) func relativeVelocity(_ A: P2VelW, _ B: P2VelW, _ p: P2PointW) -> (FW, FW) {
    (nmad(B.w, p.by, B.vx) - nmad(A.w, p.ay, A.vx), mad(B.w, p.bx, B.vy) - mad(A.w, p.ax, A.vy))
}

@inline(__always) func solveNormal(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ dA: P2DeltaW, _ dB: P2DeltaW, _ dpx: FW, _ dpy: FW, _ nx: FW, _ ny: FW, _ biasRate: FW, _ massScale: FW, _ impulseScale: FW, _ negMaxBias: FW, _ invH: FW, _ m: P2Masses, _ total: inout FW) {
    let prAx = nmad(dA.dqs, p.ay, dA.dqc * p.ax), prAy = mad(dA.dqs, p.ax, dA.dqc * p.ay)
    let prBx = nmad(dB.dqs, p.by, dB.dqc * p.bx), prBy = mad(dB.dqs, p.bx, dB.dqc * p.by)
    let s = mad(dpx + prBx - prAx, nx, mad(dpy + prBy - prAy, ny, p.base))
    let zero = FW()
    let one = FW(repeating: 1)
    let soft = vstep(s, zero)
    let hard = one - soft
    let bias = soft * vmax(biasRate * s, negMaxBias) + hard * (s * invH)
    let ms = mad(soft, massScale, hard)
    let isc = soft * impulseScale
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vn = mad(dvx, nx, dvy * ny)
    let impulse = nmad(p.nMass * ms, vn + bias, -(isc * p.nImp))
    let newImpulse = vmax(p.nImp + impulse, zero)
    let applied = newImpulse - p.nImp
    p.nImp = newImpulse
    p.maxN = vmax(p.maxN, applied)
    total += newImpulse
    applyImpulse(&A, &B, p, applied * nx, applied * ny, m)
}

@inline(__always) func solveTangent(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ tx: FW, _ ty: FW, _ friction: FW, _ m: P2Masses) {
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vt = mad(dvx, tx, dvy * ty)
    let maxF = friction * p.nImp
    let newImpulse = clampW(nmad(p.tMass, vt, p.tImp), -maxF, maxF)
    let applied = newImpulse - p.tImp
    p.tImp = newImpulse
    applyImpulse(&A, &B, p, applied * tx, applied * ty, m)
}

@inline(__always) func solveRestitution(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ nx: FW, _ ny: FW, _ e: FW, _ hasE: FW, _ negThreshold: FW, _ m: P2Masses) {
    let zero = FW()
    let one = FW(repeating: 1)
    let active = hasE * vstep(p.relV, negThreshold) * (one - vstep(p.maxN, zero))
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vn = mad(dvx, nx, dvy * ny)
    let impulse = -p.nMass * mad(e, p.relV, vn)
    let candidate = vmax(p.nImp + impulse, zero)
    let newImpulse = active * candidate + (one - active) * p.nImp
    let applied = newImpulse - p.nImp
    p.nImp = newImpulse
    p.maxN = vmax(p.maxN, applied)
    applyImpulse(&A, &B, p, applied * nx, applied * ny, m)
}

struct P2ContactKernels {
    let st: P2Buffer<P2BodyState>
    let bundles: P2Buffer<P2Bundle>
    let points: P2Buffer<P2PointW>

    @inline(__always) func masses(_ c: P2Bundle) -> P2Masses {
        P2Masses(mA: c.mA, iA: c.iA, mB: c.mB, iB: c.iB)
    }

    @inline(__always) func warmStart(_ k: Int) {
        let c = bundles[k]
        if c.flags & BundleFlags.twoPoints != 0 { warmStart(c, two: true) } else { warmStart(c, two: false) }
    }

    @inline(__always) func warmStart(_ c: P2Bundle, two: Bool) {
        var A = gatherVelocities(st, c.a)
        var B = gatherVelocities(st, c.b)
        let nx = c.nx, ny = c.ny
        let m = masses(c)
        let first = Int(c.point)
        let p1 = points[first]
        applyImpulse(&A, &B, p1, mad(p1.nImp, nx, p1.tImp * ny), nmad(p1.tImp, nx, p1.nImp * ny), m)
        if two {
            let p2 = points[first + 1]
            applyImpulse(&A, &B, p2, mad(p2.nImp, nx, p2.tImp * ny), nmad(p2.tImp, nx, p2.nImp * ny), m)
        }
        if c.flags & BundleFlags.rolling != 0 {
            A.w = nmad(m.iA, c.rollImp, A.w)
            B.w = mad(m.iB, c.rollImp, B.w)
        }
        scatterVelocities(st, c.a, c.writeA, A)
        scatterVelocities(st, c.b, c.writeB, B)
    }

    @inline(__always) func solve(_ k: Int, invH: Float, maxBias: Float, useBias: Bool) {
        let c = bundles[k]
        if c.flags & BundleFlags.twoPoints != 0 {
            solve(k, c, invH: invH, maxBias: maxBias, useBias: useBias, two: true)
        } else {
            solve(k, c, invH: invH, maxBias: maxBias, useBias: useBias, two: false)
        }
    }

    @inline(__always) func solve(_ k: Int, _ c: P2Bundle, invH: Float, maxBias: Float, useBias: Bool, two: Bool) {
        var A = gatherVelocities(st, c.a)
        var B = gatherVelocities(st, c.b)
        let dA = gatherDeltas(st, c.a)
        let dB = gatherDeltas(st, c.b)
        let dpx = dB.dpx - dA.dpx, dpy = dB.dpy - dA.dpy
        let nx = c.nx, ny = c.ny
        let m = masses(c)
        let biasRate = useBias ? c.biasRate : FW()
        let massScale = useBias ? c.massScale : FW(repeating: 1)
        let impulseScale = useBias ? c.impulseScale : FW()
        let negMaxBias = FW(repeating: -maxBias)
        let invHW = FW(repeating: invH)
        let first = Int(c.point)
        var total = FW()
        solveNormal(&points[first], &A, &B, dA, dB, dpx, dpy, nx, ny, biasRate, massScale, impulseScale, negMaxBias, invHW, m, &total)
        if two { solveNormal(&points[first + 1], &A, &B, dA, dB, dpx, dpy, nx, ny, biasRate, massScale, impulseScale, negMaxBias, invHW, m, &total) }
        let friction = c.friction
        solveTangent(&points[first], &A, &B, ny, -nx, friction, m)
        if two { solveTangent(&points[first + 1], &A, &B, ny, -nx, friction, m) }
        if c.flags & BundleFlags.rolling != 0 {
            let delta = -c.rollMass * (B.w - A.w)
            let lambda = c.rollImp
            let maxLambda = c.rollRes * total
            let next = clampW(lambda + delta, -maxLambda, maxLambda)
            bundles[k].rollImp = next
            let applied = next - lambda
            A.w = nmad(m.iA, applied, A.w)
            B.w = mad(m.iB, applied, B.w)
        }
        scatterVelocities(st, c.a, c.writeA, A)
        scatterVelocities(st, c.b, c.writeB, B)
    }

    @inline(__always) func restitution(_ k: Int, threshold: Float) {
        let c = bundles[k]
        guard c.flags & BundleFlags.restitution != 0 else { return }
        var A = gatherVelocities(st, c.a)
        var B = gatherVelocities(st, c.b)
        let nx = c.nx, ny = c.ny
        let m = masses(c)
        let e = c.restitution
        let hasE = FW(repeating: 1) - vstep(e, FW())
        let negThreshold = FW(repeating: -threshold)
        let first = Int(c.point)
        solveRestitution(&points[first], &A, &B, nx, ny, e, hasE, negThreshold, m)
        if c.flags & BundleFlags.twoPoints != 0 { solveRestitution(&points[first + 1], &A, &B, nx, ny, e, hasE, negThreshold, m) }
        scatterVelocities(st, c.a, c.writeA, A)
        scatterVelocities(st, c.b, c.writeB, B)
    }
}

extension P2World {
    func colorContacts() {
        var bits: [UInt32] = []
        swap(&bits, &colorBits)
        defer { swap(&bits, &colorBits) }
        if contacts.count > 0 {
            if bits.count < sims.count { bits = Array(repeating: 0, count: sims.count) }
            else { for i in 0..<sims.count { bits[i] = 0 } }
        }
        let countSlots = 2 * (p2ColorCount + 1)
        colorCounts.removeAll()
        colorCounts.resize(countSlots, 0)
        let cs = contacts
        let contactCount = contacts.count
        let st = states
        let counts = colorCounts
        for i in 0..<contactCount {
            cs[i].color = p2Uncolored
            guard cs[i].flags & (ContactFlags.touching | ContactFlags.sensor) == ContactFlags.touching else { continue }
            let a = Int(cs[i].bodyA), b = Int(cs[i].bodyB)
            let fa = st[a].flags, fb = st[b].flags
            guard (fa | fb) & BodyFlags.awake != 0 else { continue }
            let dynA = fa & BodyFlags.dynamic != 0, dynB = fb & BodyFlags.dynamic != 0
            var color = p2OverflowColor
            if dynA && dynB {
                let available = ~(bits[a] | bits[b]) & ((1 << p2DynamicColorCount) - 1)
                if available != 0 {
                    color = available.trailingZeroBitCount
                    let mask: UInt32 = 1 << color
                    bits[a] |= mask
                    bits[b] |= mask
                }
            } else if dynA || dynB {
                let body = dynA ? a : b
                let available = ~bits[body] & ((1 << p2ColorCount) - 2)
                if available != 0 {
                    color = available.trailingZeroBitCount
                    bits[body] |= 1 << color
                }
            }
            let one = color != p2OverflowColor && cs[i].manifold.count < 2 ? 1 : 0
            counts[2 * color + one] += 1
            cs[i].color = UInt8(color << 1 | one)
        }
        colorStart.removeAll()
        colorStart.resize(2 * (p2ColorCount + 1) + 1, 0)
        let starts = colorStart
        var total = 0
        var pointTotal = 0
        bundleMeta.removeAll()
        for k in 0...p2ColorCount {
            for one in 0...1 {
                starts[2 * k + one] = Int32(total)
                let n = Int(counts[2 * k + one])
                let b = k == p2OverflowColor ? n : (n + p2Lanes - 1) / p2Lanes
                let perBundle = one == 1 ? 1 : 2
                for _ in 0..<b {
                    bundleMeta.append(Int32(pointTotal << 1 | (one == 1 ? 0 : 1)))
                    pointTotal += perBundle
                }
                total += b
            }
        }
        starts[2 * (p2ColorCount + 1)] = Int32(total)
        slots.removeAll()
        slots.resize(total * p2Lanes, -1)
        let fill = counts
        for k in 0..<countSlots { fill[k] = 0 }
        let sl = slots
        for i in 0..<contactCount {
            let key = Int(cs[i].color)
            guard key != Int(p2Uncolored) else { continue }
            let n = Int(fill[key])
            fill[key] += 1
            let index = key >> 1 == p2OverflowColor ? (Int(starts[key]) + n) * p2Lanes : Int(starts[key]) * p2Lanes + n
            sl[index] = Int32(i)
        }
        bundles.resize(total, P2Bundle())
        bundlePoints.resize(pointTotal, P2PointW())
    }

    func prepareBundles(_ range: Range<Int>, soft: P2Softness, staticSoft: P2Softness) {
        let st = states
        let sm = sims
        let sl = slots
        let cs = contacts
        let out = bundles
        let meta = bundleMeta
        let pointBase = bundlePoints
        for k in range {
            let base = k * p2Lanes
            let m = Int(meta[k])
            let two = m & 1 != 0
            let point = m >> 1
            out[k] = P2Bundle()
            out[k].point = Int32(point)
            pointBase[point] = P2PointW()
            if two { pointBase[point + 1] = P2PointW() }
            var flags: UInt32 = two ? BundleFlags.twoPoints : 0
            var writeA: UInt32 = 0, writeB: UInt32 = 0
            let first = cs[Int(sl[base])]
            for j in 0..<p2Lanes {
                let ci = sl[base + j]
                guard ci >= 0 else {
                    out[k].a[j] = first.bodyA
                    out[k].b[j] = first.bodyB
                    continue
                }
                let c = cs[Int(ci)]
                let ia = c.bodyA, ib = c.bodyB
                let a = Int(ia), b = Int(ib)
                out[k].a[j] = ia
                out[k].b[j] = ib
                out[k].contact[j] = ci
                if st[a].flags & BodyFlags.dynamic != 0 { writeA |= 1 << UInt32(j) }
                if st[b].flags & BodyFlags.dynamic != 0 { writeB |= 1 << UInt32(j) }
                let mA = sm[a].invMass, iA = sm[a].invI, mB = sm[b].invMass, iB = sm[b].invI
                out[k].mA[j] = mA
                out[k].iA[j] = iA
                out[k].mB[j] = mB
                out[k].iB[j] = iB
                let s = (mA == 0 || mB == 0) ? staticSoft : soft
                out[k].biasRate[j] = s.biasRate
                out[k].massScale[j] = s.massScale
                out[k].impulseScale[j] = s.impulseScale
                let n = c.manifold.normal, t = rightPerp(n)
                out[k].nx[j] = n.x
                out[k].ny[j] = n.y
                out[k].friction[j] = c.friction
                let e = c.restitution
                if e > 0 {
                    out[k].restitution[j] = e
                    flags |= BundleFlags.restitution
                }
                let rr = c.rollingResistance
                if rr > 0 {
                    out[k].rollRes[j] = rr
                    let kr = iA + iB
                    out[k].rollMass[j] = kr > 0 ? 1 / kr : 0
                    flags |= BundleFlags.rolling
                }
                let vA = st[a].v, wA = st[a].w, vB = st[b].v, wB = st[b].w
                @inline(__always) func prep(_ mp: P2ManifoldPoint, _ p: inout P2PointW) {
                    let rA = mp.anchorA, rB = mp.anchorB
                    p.ax[j] = rA.x
                    p.ay[j] = rA.y
                    p.bx[j] = rB.x
                    p.by[j] = rB.y
                    p.nImp[j] = mp.normalImpulse
                    p.tImp[j] = mp.tangentImpulse
                    p.base[j] = mp.separation - dot(rB - rA, n)
                    let rnA = cross(rA, n), rnB = cross(rB, n)
                    let kN = mA + mB + iA * rnA * rnA + iB * rnB * rnB
                    p.nMass[j] = kN > 0 ? 1 / kN : 0
                    let rtA = cross(rA, t), rtB = cross(rB, t)
                    let kT = mA + mB + iA * rtA * rtA + iB * rtB * rtB
                    p.tMass[j] = kT > 0 ? 1 / kT : 0
                    p.relV[j] = dot(n, vB + cross(wB, rB) - vA - cross(wA, rA))
                }
                prep(c.manifold.p0, &pointBase[point])
                if two && c.manifold.count > 1 { prep(c.manifold.p1, &pointBase[point + 1]) }
            }
            out[k].writeA = writeA
            out[k].writeB = writeB
            out[k].flags = flags
        }
    }

    func storeBundles(_ range: Range<Int>) {
        let cs = contacts
        let bs = bundles
        let ps = bundlePoints
        for k in range {
            let b = bs[k]
            let point = Int(b.point)
            let two = b.flags & BundleFlags.twoPoints != 0
            for lane in 0..<p2Lanes {
                let ci = Int(b.contact[lane])
                if ci < 0 { continue }
                cs[ci].manifold.p0.normalImpulse = ps[point].nImp[lane]
                cs[ci].manifold.p0.tangentImpulse = ps[point].tImp[lane]
                cs[ci].manifold.p0.maxNormalImpulse = ps[point].maxN[lane]
                if two && cs[ci].manifold.count > 1 {
                    cs[ci].manifold.p1.normalImpulse = ps[point + 1].nImp[lane]
                    cs[ci].manifold.p1.tangentImpulse = ps[point + 1].tImp[lane]
                    cs[ci].manifold.p1.maxNormalImpulse = ps[point + 1].maxN[lane]
                }
            }
        }
    }
}
