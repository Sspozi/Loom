import Foundation

public struct simd_float3x3: Sendable {
    public var columns: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)

    @inlinable public init(columns: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)) {
        self.columns = columns
    }

    public init(rows: [SIMD3<Float>]) {
        precondition(rows.count == 3)
        self = Self(rows[0], rows[1], rows[2]).transpose
    }

    @inlinable public init(diagonal d: SIMD3<Float>) {
        self.init(SIMD3(d.x, 0, 0), SIMD3(0, d.y, 0), SIMD3(0, 0, d.z))
    }

    @inlinable public init(_ scalar: Float) {
        self.init(diagonal: SIMD3(repeating: scalar))
    }

    @inlinable public subscript(column: Int) -> SIMD3<Float> {
        switch column {
        case 0: return columns.0
        case 1: return columns.1
        case 2: return columns.2
        default: preconditionFailure("Column index is out of range")
        }
    }

    public var determinant: Float { simd_determinant(self) }

    @inlinable public static func + (a: Self, b: Self) -> Self {
        Self(a[0] + b[0], a[1] + b[1], a[2] + b[2])
    }

    @inlinable public static func += (a: inout Self, b: Self) { a = a + b }

    @inlinable public static func - (a: Self, b: Self) -> Self {
        Self(a[0] - b[0], a[1] - b[1], a[2] - b[2])
    }

    @inlinable public static func * (a: Self, b: Float) -> Self {
        Self(a[0] * b, a[1] * b, a[2] * b)
    }

    @inlinable public static func * (a: Float, b: Self) -> Self { b * a }

    @inlinable public static func * (a: Self, b: Self) -> Self {
        Self(a * b[0], a * b[1], a * b[2])
    }

    @inlinable public init(_ column0: SIMD3<Float>, _ column1: SIMD3<Float>, _ column2: SIMD3<Float>) {
        columns = (column0, column1, column2)
    }

    public init(_ quaternion: simd_quatf) {
        let q = quaternion.vector
        let xx = q.x * q.x, yy = q.y * q.y, zz = q.z * q.z
        let xy = q.x * q.y, xz = q.x * q.z, yz = q.y * q.z
        let xw = q.x * q.w, yw = q.y * q.w, zw = q.z * q.w
        columns = (
            SIMD3(1 - 2 * (yy + zz), 2 * (xy + zw), 2 * (xz - yw)),
            SIMD3(2 * (xy - zw), 1 - 2 * (zz + xx), 2 * (yz + xw)),
            SIMD3(2 * (xz + yw), 2 * (yz - xw), 1 - 2 * (yy + xx))
        )
    }

    public var transpose: simd_float3x3 {
        let (a, b, c) = columns
        return simd_float3x3(SIMD3(a.x, b.x, c.x), SIMD3(a.y, b.y, c.y), SIMD3(a.z, b.z, c.z))
    }

    public var inverse: simd_float3x3 {
        let (a, b, c) = columns
        let scale = 1 / simd_determinant(self)
        return simd_float3x3(simd_cross(b, c) * scale, simd_cross(c, a) * scale, simd_cross(a, b) * scale).transpose
    }

    @inlinable public static func * (matrix: simd_float3x3, vector: SIMD3<Float>) -> SIMD3<Float> {
        matrix.columns.0 * vector.x + matrix.columns.1 * vector.y + matrix.columns.2 * vector.z
    }
}

public struct simd_float4x4: Equatable, Sendable {
    public var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

    @inlinable public init(columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) {
        self.columns = columns
    }

    public init(_ quaternion: simd_quatf) {
        let (a, b, c) = simd_float3x3(quaternion).columns
        columns = (SIMD4(a, 0), SIMD4(b, 0), SIMD4(c, 0), SIMD4(0, 0, 0, 1))
    }

    @inlinable public init(diagonal: SIMD4<Float>) {
        columns = (SIMD4(diagonal.x, 0, 0, 0), SIMD4(0, diagonal.y, 0, 0), SIMD4(0, 0, diagonal.z, 0), SIMD4(0, 0, 0, diagonal.w))
    }

    @inlinable public subscript(column: Int) -> SIMD4<Float> {
        switch column {
        case 0: return columns.0
        case 1: return columns.1
        case 2: return columns.2
        case 3: return columns.3
        default: preconditionFailure("Column index is out of range")
        }
    }

    public var inverse: simd_float4x4 {
        let (a, b, c, d) = columns
        let minors = Minors(self)
        let l = minors.lower, u = minors.upper
        let scale = 1 / minors.determinant
        let column0 = SIMD4<Float>(
            b.y * u.5 - b.z * u.4 + b.w * u.3,
            a.z * u.4 - a.y * u.5 - a.w * u.3,
            d.y * l.5 - d.z * l.4 + d.w * l.3,
            c.z * l.4 - c.y * l.5 - c.w * l.3)
        let column1 = SIMD4<Float>(
            b.z * u.2 - b.x * u.5 - b.w * u.1,
            a.x * u.5 - a.z * u.2 + a.w * u.1,
            d.z * l.2 - d.x * l.5 - d.w * l.1,
            c.x * l.5 - c.z * l.2 + c.w * l.1)
        let column2 = SIMD4<Float>(
            b.x * u.4 - b.y * u.2 + b.w * u.0,
            a.y * u.2 - a.x * u.4 - a.w * u.0,
            d.x * l.4 - d.y * l.2 + d.w * l.0,
            c.y * l.2 - c.x * l.4 - c.w * l.0)
        let column3 = SIMD4<Float>(
            b.y * u.1 - b.x * u.3 - b.z * u.0,
            a.x * u.3 - a.y * u.1 + a.z * u.0,
            d.y * l.1 - d.x * l.3 - d.z * l.0,
            c.x * l.3 - c.y * l.1 + c.z * l.0)
        return simd_float4x4(columns: (column0 * scale, column1 * scale, column2 * scale, column3 * scale))
    }

    public var transpose: simd_float4x4 {
        let (a, b, c, d) = columns
        return simd_float4x4(columns: (SIMD4(a.x, b.x, c.x, d.x), SIMD4(a.y, b.y, c.y, d.y), SIMD4(a.z, b.z, c.z, d.z), SIMD4(a.w, b.w, c.w, d.w)))
    }

    @inlinable public static func == (left: simd_float4x4, right: simd_float4x4) -> Bool {
        left.columns == right.columns
    }

    @inlinable public static func * (matrix: simd_float4x4, vector: SIMD4<Float>) -> SIMD4<Float> {
        let firstHalf = matrix.columns.0 * vector.x + matrix.columns.1 * vector.y
        return firstHalf + matrix.columns.2 * vector.z + matrix.columns.3 * vector.w
    }

    @inlinable public static func * (left: simd_float4x4, right: simd_float4x4) -> simd_float4x4 {
        simd_float4x4(columns: (left * right.columns.0, left * right.columns.1, left * right.columns.2, left * right.columns.3))
    }

    fileprivate struct Minors {
        let lower: (Float, Float, Float, Float, Float, Float)
        let upper: (Float, Float, Float, Float, Float, Float)

        init(_ matrix: simd_float4x4) {
            lower = Self.pairs(matrix.columns.0, matrix.columns.1)
            upper = Self.pairs(matrix.columns.2, matrix.columns.3)
        }

        var determinant: Float {
            let firstHalf = lower.0 * upper.5 - lower.1 * upper.4 + lower.2 * upper.3
            return firstHalf + lower.3 * upper.2 - lower.4 * upper.1 + lower.5 * upper.0
        }

        private static func pairs(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> (Float, Float, Float, Float, Float, Float) {
            (a.x * b.y - b.x * a.y, a.x * b.z - b.x * a.z, a.x * b.w - b.x * a.w,
             a.y * b.z - b.y * a.z, a.y * b.w - b.y * a.w, a.z * b.w - b.z * a.w)
        }
    }
}

public let matrix_identity_float4x4 = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)))

@inlinable public func simd_equal(_ a: simd_float4x4, _ b: simd_float4x4) -> Bool { a == b }

public func simd_determinant(_ matrix: simd_float3x3) -> Float {
    simd_dot(matrix.columns.0, simd_cross(matrix.columns.1, matrix.columns.2))
}

public func simd_determinant(_ matrix: simd_float4x4) -> Float {
    simd_float4x4.Minors(matrix).determinant
}
