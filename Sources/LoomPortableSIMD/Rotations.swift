import Foundation

extension simd_quatf {
    public var angle: Float { 2 * Foundation.atan2f(simd_length(imag), real) }
    public var axis: SIMD3<Float> { simd_normalize(imag) }

    public init(from: SIMD3<Float>, to: SIMD3<Float>) {
        let middle = from + to
        if simd_dot(from, to) >= 0 {
            self.init(half: simd_normalize(middle), of: from)
        } else if simd_length_squared(middle) > 0 {
            let half = simd_normalize(middle)
            self = Self(half: simd_normalize(half + to), of: half) * Self(half: simd_normalize(from + half), of: from)
        } else {
            let size = simd_abs(from)
            let axis: SIMD3<Float> = size.x <= size.y && size.x <= size.z ? SIMD3(1, 0, 0) : size.y <= size.z ? SIMD3(0, 1, 0) : SIMD3(0, 0, 1)
            self.init(vector: SIMD4(simd_normalize(simd_cross(from, axis)), 0))
        }
    }

    private init(half: SIMD3<Float>, of from: SIMD3<Float>) {
        self.init(vector: SIMD4(simd_cross(from, half), simd_dot(from, half)))
    }

    @inlinable public static func * (a: Self, b: Self) -> Self {
        let imaginary = a.real * b.imag + b.real * a.imag + simd_cross(a.imag, b.imag)
        let real = a.real * b.real - simd_dot(a.imag, b.imag)
        return Self(vector: SIMD4(imaginary, real))
    }

    public init(_ matrix: simd_float3x3) {
        let (a, b, c) = matrix.columns
        let trace = a.x + b.y + c.z
        if trace >= 0 {
            let r = 2 * (1 + trace).squareRoot()
            self.init(ix: (b.z - c.y) / r, iy: (c.x - a.z) / r, iz: (a.y - b.x) / r, r: r / 4)
        } else if a.x >= b.y, a.x >= c.z {
            let r = 2 * (1 - b.y - c.z + a.x).squareRoot()
            self.init(ix: r / 4, iy: (a.y + b.x) / r, iz: (a.z + c.x) / r, r: (b.z - c.y) / r)
        } else if b.y >= c.z {
            let r = 2 * (1 - a.x - c.z + b.y).squareRoot()
            self.init(ix: (a.y + b.x) / r, iy: r / 4, iz: (b.z + c.y) / r, r: (c.x - a.z) / r)
        } else {
            let r = 2 * (1 - a.x - b.y + c.z).squareRoot()
            self.init(ix: (a.z + c.x) / r, iy: (b.z + c.y) / r, iz: r / 4, r: (a.y - b.x) / r)
        }
    }
}

@inlinable public func simd_act(_ q: simd_quatf, _ v: SIMD3<Float>) -> SIMD3<Float> { q.act(v) }

@inlinable public func simd_normalize(_ q: simd_quatf) -> simd_quatf {
    simd_quatf(vector: simd_normalize(q.vector))
}

public func simd_slerp(_ start: simd_quatf, _ end: simd_quatf, _ t: Float) -> simd_quatf {
    let from = start.vector
    let to = simd_dot(from, end.vector) >= 0 ? end.vector : -end.vector
    let angle = 2 * Foundation.atan2f(simd_length(from - to), simd_length(from + to))
    let scale = 1 / sinc(angle)
    let fromWeight = sinc((1 - t) * angle) * scale * (1 - t)
    let toWeight = sinc(t * angle) * scale * t
    return simd_quatf(vector: simd_normalize(fromWeight * from + toWeight * to))
}

private func sinc(_ x: Float) -> Float {
    x == 0 ? 1 : Foundation.sinf(x) / x
}
