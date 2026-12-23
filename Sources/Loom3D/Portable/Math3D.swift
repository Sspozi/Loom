import Foundation
import LoomSIMD

public typealias F3 = SIMD3<Float>
public typealias F4 = SIMD4<Float>
public typealias M4 = simd_float4x4

enum M3D {
    static let identity = matrix_identity_float4x4

    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> M4 {
        let y = 1 / tan(fovY * 0.5)
        let x = y / aspect
        let z = far / (near - far)
        return M4(columns: (F4(x, 0, 0, 0), F4(0, y, 0, 0), F4(0, 0, z, -1), F4(0, 0, z * near, 0)))
    }

    static func ortho(halfWidth w: Float, halfHeight h: Float, near: Float, far: Float) -> M4 {
        let z = 1 / (near - far)
        return M4(columns: (F4(1 / w, 0, 0, 0), F4(0, 1 / h, 0, 0), F4(0, 0, z, 0), F4(0, 0, near * z, 1)))
    }

    static func lookAt(eye: F3, target: F3, up: F3 = F3(0, 1, 0)) -> M4 {
        var f = target - eye
        let lf = simd_length(f)
        f = lf > 1e-6 ? f / lf : F3(0, 0, -1)
        var u = up
        if abs(simd_dot(f, u)) > 0.999 { u = F3(0, 0, -1) }
        let s = simd_normalize(simd_cross(f, u))
        let t = simd_cross(s, f)
        return M4(columns: (
            F4(s.x, t.x, -f.x, 0),
            F4(s.y, t.y, -f.y, 0),
            F4(s.z, t.z, -f.z, 0),
            F4(-simd_dot(s, eye), -simd_dot(t, eye), simd_dot(f, eye), 1)
        ))
    }

    @inline(__always)
    static func trs(_ t: F3, _ degrees: F3, _ s: F3) -> M4 {
        if (degrees.x.bitPattern | degrees.y.bitPattern | degrees.z.bitPattern) == 0 {
            let c0 = F3(1, 0, -0.0) * s.x
            let c1 = F3(0, 1, 0) * s.y
            let c2 = F3(0, 0, 1) * s.z
            return M4(columns: (F4(c0, 0), F4(c1, 0), F4(c2, 0), F4(t, 1)))
        }
        let r = degrees * (Float.pi / 180)
        let cx = cos(r.x), sx = sin(r.x), cy = cos(r.y), sy = sin(r.y), cz = cos(r.z), sz = sin(r.z)
        let c0 = F3(cy * cz, cy * sz, -sy)
        let c1 = F3(sx * sy * cz - cx * sz, sx * sy * sz + cx * cz, sx * cy)
        let c2 = F3(cx * sy * cz + sx * sz, cx * sy * sz - sx * cz, cx * cy)
        return M4(columns: (F4(c0 * s.x, 0), F4(c1 * s.y, 0), F4(c2 * s.z, 0), F4(t, 1)))
    }

    @inline(__always)
    static func tqs(_ t: F3, _ q: simd_quatf, _ s: F3) -> M4 {
        let r = simd_float3x3(q)
        return M4(columns: (F4(r.columns.0 * s.x, 0), F4(r.columns.1 * s.y, 0), F4(r.columns.2 * s.z, 0), F4(t, 1)))
    }

    @inline(__always)
    static func transformBounds(_ m: M4, _ lo: F3, _ hi: F3) -> (F3, F3) {
        let c = (lo + hi) * 0.5, e = (hi - lo) * 0.5
        let wc = (m * F4(c, 1))
        let a0 = simd_abs(F3(m.columns.0.x, m.columns.0.y, m.columns.0.z))
        let a1 = simd_abs(F3(m.columns.1.x, m.columns.1.y, m.columns.1.z))
        let a2 = simd_abs(F3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        let we = a0 * e.x + a1 * e.y + a2 * e.z
        let center = F3(wc.x, wc.y, wc.z)
        return (center - we, center + we)
    }

    static func frustumPlanes(_ m: M4) -> [F4] {
        let r0 = F4(m.columns.0.x, m.columns.1.x, m.columns.2.x, m.columns.3.x)
        let r1 = F4(m.columns.0.y, m.columns.1.y, m.columns.2.y, m.columns.3.y)
        let r2 = F4(m.columns.0.z, m.columns.1.z, m.columns.2.z, m.columns.3.z)
        let r3 = F4(m.columns.0.w, m.columns.1.w, m.columns.2.w, m.columns.3.w)
        return [r3 + r0, r3 - r0, r3 + r1, r3 - r1, r2, r3 - r2].map { p in
            let l = simd_length(F3(p.x, p.y, p.z))
            return l > 0 ? p / l : p
        }
    }

    @inline(__always)
    static func boxVisible(_ planes: [F4], _ lo: F3, _ hi: F3, margin: Float) -> Bool {
        let c = (lo + hi) * 0.5, e = (hi - lo) * 0.5
        for i in 0..<6 {
            let p = planes[i]
            let n = F3(p.x, p.y, p.z)
            let d = simd_dot(n, c) + p.w
            let r = simd_dot(simd_abs(n), e)
            if d + r < -margin { return false }
        }
        return true
    }

    static func rayBox(_ o: F3, _ d: F3, _ lo: F3, _ hi: F3) -> Float? {
        guard o.x.isFinite, o.y.isFinite, o.z.isFinite,
              d.x.isFinite, d.y.isFinite, d.z.isFinite,
              lo.x.isFinite, lo.y.isFinite, lo.z.isFinite,
              hi.x.isFinite, hi.y.isFinite, hi.z.isFinite else { return nil }
        var tmin: Float = 0, tmax = Float.greatestFiniteMagnitude
        for a in 0..<3 {
            if abs(d[a]) < 1e-9 {
                if o[a] < lo[a] || o[a] > hi[a] { return nil }
                continue
            }
            var t0 = (lo[a] - o[a]) / d[a], t1 = (hi[a] - o[a]) / d[a]
            if t0 > t1 { swap(&t0, &t1) }
            tmin = max(tmin, t0)
            tmax = min(tmax, t1)
            if tmin > tmax { return nil }
        }
        return tmin
    }
}

extension Float {
    func clamped(_ r: ClosedRange<Float>) -> Float { Swift.min(Swift.max(self, r.lowerBound), r.upperBound) }
}
