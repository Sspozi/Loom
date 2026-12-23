import Foundation
import LoomPortableSIMD
import XCTest
#if canImport(simd)
import simd
#endif

private typealias Matrix3 = LoomPortableSIMD.simd_float3x3
private typealias Matrix4 = LoomPortableSIMD.simd_float4x4
private typealias Quaternion = LoomPortableSIMD.simd_quatf
private typealias Columns3 = (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
private typealias Columns4 = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

private func scalars(_ columns: Columns3) -> [Float] {
    [columns.0, columns.1, columns.2].flatMap { [$0.x, $0.y, $0.z] }
}

private func scalars(_ columns: Columns4) -> [Float] {
    [columns.0, columns.1, columns.2, columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
}

private func scalars(_ vector: SIMD4<Float>) -> [Float] { [vector.x, vector.y, vector.z, vector.w] }

private func largest(_ scalars: [Float]) -> Float { scalars.reduce(0) { max($0, abs($1)) } }

final class PortableSIMDTests: XCTestCase {
    private let identity3: Columns3 = (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1))

    private func assertClose(_ actual: [Float], _ expected: [Float], _ tolerance: Float = 1e-6, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, message, line: line)
        for (a, e) in zip(actual, expected) { XCTAssertEqual(a, e, accuracy: tolerance, message, line: line) }
    }

    func testColumnMajorLayoutAndProducts() {
        let columns: Columns4 = (SIMD4(1, 2, 3, 4), SIMD4(5, 6, 7, 8), SIMD4(9, 10, 11, 12), SIMD4(13, 14, 15, 16))
        let matrix = Matrix4(columns: columns)
        XCTAssertEqual((0..<4).map { matrix[$0] }, [columns.0, columns.1, columns.2, columns.3])
        XCTAssertEqual(matrix * SIMD4(1, 0, 0, 0), columns.0)
        XCTAssertEqual(matrix * SIMD4(1, 2, 3, 4), SIMD4(90, 100, 110, 120))
        XCTAssertEqual(matrix * portableIdentity, matrix)
        XCTAssertEqual(portableIdentity * matrix, matrix)

        let translation = Matrix4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(10, 20, 30, 1)))
        let scale = Matrix4(columns: (SIMD4(2, 0, 0, 0), SIMD4(0, 3, 0, 0), SIMD4(0, 0, 4, 0), SIMD4(0, 0, 0, 1)))
        XCTAssertEqual((translation * scale)[3], SIMD4(10, 20, 30, 1))
        XCTAssertEqual((scale * translation)[3], SIMD4(20, 60, 120, 1))
        XCTAssertNotEqual(translation * scale, scale * translation)
        XCTAssertEqual(Matrix4(diagonal: SIMD4(2, 3, 4, 1)), scale)

        let small = Matrix3(SIMD3(1, 2, 3), SIMD3(4, 5, 6), SIMD3(7, 8, 9))
        XCTAssertEqual(small * SIMD3(1, 2, 3), SIMD3(30, 36, 42))
        XCTAssertEqual(scalars(small.transpose.columns), [1, 4, 7, 2, 5, 8, 3, 6, 9])
    }

    func testTransposeEqualityAndRotationMatrix() {
        let matrix = Matrix4(columns: (SIMD4(1, 2, 3, 4), SIMD4(5, 6, 7, 8), SIMD4(9, 10, 11, 12), SIMD4(13, 14, 15, 16)))
        XCTAssertEqual(matrix.transpose[1], SIMD4(2, 6, 10, 14))
        XCTAssertTrue(LoomPortableSIMD.simd_equal(matrix.transpose.transpose, matrix))
        XCTAssertFalse(LoomPortableSIMD.simd_equal(matrix.transpose, matrix))
        let turn = Matrix4(Quaternion(angle: .pi / 2, axis: SIMD3(0, 0, 1)))
        assertClose(scalars(turn * SIMD4(1, 0, 0, 1)), [0, 1, 0, 1])
        let quarter = Quaternion(angle: .pi / 2, axis: SIMD3(0, 0, 1))
        XCTAssertEqual(quarter.axis, SIMD3(0, 0, 1))
        XCTAssertEqual(LoomPortableSIMD.simd_act(quarter, SIMD3(1, 2, 3)), quarter.act(SIMD3(1, 2, 3)))
    }

    func testInertiaMatrixProducts() {
        let m = Matrix3(rows: [SIMD3(1, 2, 3), SIMD3(0, 4, 5), SIMD3(0, 0, 6)])
        XCTAssertEqual(m[1], SIMD3(2, 4, 0))
        XCTAssertEqual(m.determinant, 24)
        let d = Matrix3(diagonal: SIMD3(2, 3, 4))
        XCTAssertEqual((m * d)[2], SIMD3(12, 20, 24))
        XCTAssertEqual((d * m)[2], SIMD3(6, 15, 24))
        var sum = Matrix3(0)
        sum += 2 * m
        sum += Matrix3(1)
        XCTAssertEqual(scalars((sum - m * 2).columns), scalars(identity3))
    }

    func testQuaternionCompositionOrder() {
        let x = Quaternion(angle: .pi / 2, axis: SIMD3(1, 0, 0))
        let y = Quaternion(angle: .pi / 2, axis: SIMD3(0, 1, 0))
        let q = LoomPortableSIMD.simd_normalize(Quaternion(vector: (y * x).vector * 3))
        assertClose(scalars(q.vector), [0.5, 0.5, -0.5, 0.5])
        assertClose(scalars(Matrix3(q).columns), scalars((Matrix3(y) * Matrix3(x)).columns))
    }

    func testQuaternionInverseUndoesTheRotationAtAnyLength() {
        for vector in [SIMD4<Float>(0.5, 0.5, -0.5, 0.5), SIMD4(1, -2, 3, 4), SIMD4(0.01, 0, 0.02, -0.03)] {
            let q = Quaternion(vector: vector)
            assertClose(scalars((q * q.inverse).vector), [0, 0, 0, 1])
            #if canImport(simd)
            assertClose(scalars(q.inverse.vector), scalars(simd.simd_quatf(vector: vector).inverse.vector), 4e-6 * largest(scalars(q.inverse.vector)))
            #endif
        }
    }

    func testRotationBetweenTwoDirections() {
        let directions = [SIMD3<Float>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(-1, 0, 0), SIMD3(0.6, 0, -0.8), SIMD3(-0.48, 0.6, 0.64), SIMD3(-0.6, 0.0001, 0.8)]
            .map { LoomPortableSIMD.simd_normalize($0) }
        for from in directions {
            for to in directions + [-from] {
                let turn = Quaternion(from: from, to: to), turned = turn.act(from)
                assertClose([turned.x, turned.y, turned.z], [to.x, to.y, to.z], 2e-6)
                assertClose([LoomPortableSIMD.simd_length(turn.vector)], [1], 1e-6)
                let expected = atan2f(LoomPortableSIMD.simd_length(LoomPortableSIMD.simd_cross(from, to)), LoomPortableSIMD.simd_dot(from, to))
                assertClose([turn.angle], [expected], 2e-6)
                #if canImport(simd)
                let apple = simd.simd_quatf(from: from, to: to)
                assertClose([turn.angle], [apple.angle], 2e-6)
                if to != -from { assertClose(scalars(turn.vector), scalars(apple.vector), 2e-6) }
                #endif
            }
        }
    }

    func testDeterminantsAndInverses() {
        let identity = Matrix3(identity3.0, identity3.1, identity3.2)
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(identity), 1)
        XCTAssertEqual(scalars(identity.inverse.columns), scalars(identity3))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(portableIdentity), 1)
        XCTAssertEqual(portableIdentity.inverse, portableIdentity)

        let mirrored = Matrix3(SIMD3(-2, 0, 0), SIMD3(0, 4, 0), SIMD3(0, 0, 0.5))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(mirrored), -4)
        assertClose(scalars(mirrored.inverse.columns), [-0.5, 0, 0, 0, 0.25, 0, 0, 0, 2])
        let sheared = Matrix3(SIMD3(1, 0, 5), SIMD3(2, 1, 6), SIMD3(3, 4, 0))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(sheared), 1)
        assertClose(scalars(sheared.inverse.columns), [-24, 20, -5, 18, -15, 4, 5, -4, 1], 1e-4)

        let transform = Matrix4(columns: (SIMD4(0, 2, 0, 0), SIMD4(-4, 0, 0, 0), SIMD4(0, 0, -0.5, 0), SIMD4(3, 5, 7, 1)))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(transform), -4)
        assertClose(scalars(transform.inverse.columns), [0, -0.25, 0, 0, 0.5, 0, 0, 0, 0, 0, -2, 0, -2.5, 0.75, 14, 1])
        let general = Matrix4(columns: (SIMD4(1, 1, 1, -1), SIMD4(1, 1, -1, 1), SIMD4(1, -1, 1, 1), SIMD4(-1, 1, 1, 1)))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(general), -16)
        assertClose(scalars(general.inverse.columns), scalars(general.columns).map { $0 / 4 })
    }

    func testSingularAndNearlySingularInverses() {
        let flat = Matrix3(SIMD3(1, 2, 3), SIMD3(2, 4, 6), SIMD3(0, 1, 0))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(flat), 0)
        XCTAssertFalse(scalars(flat.inverse.columns).allSatisfy(\.isFinite))
        let flat4 = Matrix4(columns: (SIMD4(1, 2, 3, 0), SIMD4(2, 4, 6, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 0, 1)))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(flat4), 0)
        XCTAssertFalse(scalars(flat4.inverse.columns).allSatisfy(\.isFinite))

        let step: Float = 0x1p-12
        let near = Matrix3(SIMD3(1, 1, 0), SIMD3(1, 1 + step, 0), SIMD3(0, 0, 1))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(near), step)
        XCTAssertEqual(scalars(near.inverse.columns), [4097, -4096, 0, -4096, 4096, 0, 0, 0, 1])
        let near4 = Matrix4(columns: (SIMD4(1, 1, 0, 0), SIMD4(1, 1 + step, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(near4), step)
        XCTAssertEqual(scalars(near4.inverse.columns), [4097, -4096, 0, 0, -4096, 4096, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
    }

    func testRotationMatricesConvertBothWays() {
        let half = Float(0.5).squareRoot()
        let cases: [(SIMD4<Float>, [Float])] = [
            (SIMD4(0, 0, 0, 1), [1, 0, 0, 0, 1, 0, 0, 0, 1]),
            (SIMD4(0.5, 0.5, 0.5, 0.5), [0, 1, 0, 0, 0, 1, 1, 0, 0]),
            (SIMD4(0, 0, half, half), [0, 1, 0, -1, 0, 0, 0, 0, 1]),
            (SIMD4(1, 0, 0, 0), [1, 0, 0, 0, -1, 0, 0, 0, -1]),
            (SIMD4(0, 1, 0, 0), [-1, 0, 0, 0, 1, 0, 0, 0, -1]),
            (SIMD4(0, 0, 1, 0), [-1, 0, 0, 0, -1, 0, 0, 0, 1]),
            (SIMD4(0.8, 0.4, 0.4, 0.2), [0.36, 0.8, 0.48, 0.48, -0.6, 0.64, 0.8, 0, -0.6]),
            (SIMD4(0.4, 0.8, 0.4, 0.2), [-0.6, 0.8, 0, 0.48, 0.36, 0.8, 0.64, 0.48, -0.6]),
            (SIMD4(0.4, 0.4, 0.8, 0.2), [-0.6, 0.64, 0.48, 0, -0.6, 0.8, 0.8, 0.48, 0.36]),
        ]
        for (vector, expected) in cases {
            let matrix = Matrix3(Quaternion(vector: vector))
            assertClose(scalars(matrix.columns), expected, 1e-6, "\(vector)")
            assertClose(scalars(Quaternion(matrix).vector), scalars(vector), 1e-6, "\(vector)")
        }
    }

    func testSlerpCoversShortParallelAndOppositeArcs() {
        let start = SIMD4<Float>(0, 0, 0, 1), quarter = Float.pi / 4
        func turn(_ angle: Float) -> SIMD4<Float> { SIMD4(0, 0, sin(angle / 2), cos(angle / 2)) }
        func slerp(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> [Float] {
            scalars(LoomPortableSIMD.simd_slerp(Quaternion(vector: a), Quaternion(vector: b), t).vector)
        }
        assertClose(slerp(start, turn(.pi / 2), 0), scalars(start))
        assertClose(slerp(start, turn(.pi / 2), 1), scalars(turn(.pi / 2)))
        assertClose(slerp(start, turn(.pi / 2), 0.5), scalars(turn(quarter)))
        assertClose(slerp(start, turn(2), 0.25), scalars(turn(0.5)))
        assertClose(slerp(start, -turn(.pi / 2), 0.5), scalars(turn(quarter)))
        assertClose(slerp(start, start, 0.3), scalars(start))
        assertClose(slerp(start, -start, 0.5), scalars(start))
        assertClose(slerp(start, turn(1e-4), 0.5), scalars(turn(5e-5)), 1e-7)
        assertClose(slerp(start, turn(.pi - 1e-3), 0.5), scalars(turn(.pi / 2 - 5e-4)))
        assertClose(slerp(start, SIMD4(0, 0, 1, 0), 0.5), scalars(turn(.pi / 2)))
        assertClose(slerp(start * 3, start * 3, 0.5), scalars(start))
    }

    #if canImport(simd)
    private func checkAgainstApple(_ columns: Columns3, line: UInt = #line) {
        let apple = simd.simd_float3x3(columns.0, columns.1, columns.2), portable = Matrix3(columns.0, columns.1, columns.2)
        let size = largest(scalars(columns)), cube = size * size * size
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(portable), simd.simd_determinant(apple), accuracy: 2e-6 * cube, line: line)
        XCTAssertEqual(scalars(portable.transpose.columns), scalars(apple.transpose.columns), line: line)
        checkInverses(scalars(portable.inverse.columns), scalars(apple.inverse.columns), size: size, line: line)
        assertClose(scalars(Quaternion(portable).vector).filter(\.isFinite), scalars(simd.simd_quatf(apple).vector).filter(\.isFinite), 2e-6 * max(1, size), line: line)
    }

    private func checkAgainstApple(_ columns: Columns4, _ other: Columns4, line: UInt = #line) {
        let apple = simd.simd_float4x4(columns: columns), portable = Matrix4(columns: columns)
        let size = largest(scalars(columns))
        XCTAssertEqual(LoomPortableSIMD.simd_determinant(portable), simd.simd_determinant(apple), accuracy: 4e-6 * size * size * size * size, line: line)
        checkInverses(scalars(portable.inverse.columns), scalars(apple.inverse.columns), size: size, line: line)
        assertClose(scalars((portable * Matrix4(columns: other)).columns), scalars((apple * simd.simd_float4x4(columns: other)).columns), 1e-6 * size * largest(scalars(other)), line: line)
        XCTAssertEqual((0..<4).map { portable[$0] }, (0..<4).map { apple[$0] }, line: line)
        XCTAssertEqual(scalars(portable.transpose.columns), scalars(apple.transpose.columns), line: line)
    }

    private func checkInverses(_ portable: [Float], _ apple: [Float], size: Float, line: UInt) {
        guard apple.allSatisfy(\.isFinite) else {
            return XCTAssertFalse(portable.allSatisfy(\.isFinite), line: line)
        }
        let inverseSize = largest(apple)
        assertClose(portable, apple, 64 * .ulpOfOne * size * inverseSize * inverseSize, line: line)
    }

    private func checkAgainstApple(_ from: SIMD4<Float>, _ to: SIMD4<Float>, _ t: Float, line: UInt = #line) {
        assertClose(scalars(LoomPortableSIMD.simd_slerp(Quaternion(vector: from), Quaternion(vector: to), t).vector),
                    scalars(simd.simd_slerp(simd.simd_quatf(vector: from), simd.simd_quatf(vector: to), t).vector), 2e-6, line: line)
    }

    func testMatchesAppleSIMD() {
        XCTAssertEqual(scalars(portableIdentity.columns), scalars(simd.matrix_identity_float4x4.columns))
        let fixed: [Columns3] = [
            identity3, (SIMD3(-2, 0, 0), SIMD3(0, 4, 0), SIMD3(0, 0, 0.5)), (SIMD3(1, 2, 3), SIMD3(2, 4, 6), SIMD3(0, 1, 0)),
            (SIMD3(1, 0, 5), SIMD3(2, 1, 6), SIMD3(3, 4, 0)), (SIMD3(1, 1, 0), SIMD3(1, 1.0001, 0), SIMD3(0, 0, 1)),
            (SIMD3(100, 0, 0), SIMD3(0, 0.01, 0), SIMD3(0, 0, 1)), (SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 0)),
            (SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 0, -1)), (SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1)), (SIMD3(-1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1)),
        ]
        for (a, b, c) in fixed {
            checkAgainstApple((a, b, c))
            checkAgainstApple((SIMD4(a, 0), SIMD4(b, 0), SIMD4(c, 0), SIMD4(3, 5, 7, 1)), (SIMD4(a, 1), SIMD4(b, 2), SIMD4(c, 3), SIMD4(4, 5, 6, 7)))
        }
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        func next() -> Float {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Float(Int32(truncatingIfNeeded: state >> 20)) / 0x1p31
        }
        func three() -> SIMD3<Float> { SIMD3(next(), next(), next()) }
        func four() -> SIMD4<Float> { SIMD4(next(), next(), next(), next()) }
        for index in 0..<20_000 {
            checkAgainstApple((three(), three(), three()))
            checkAgainstApple((four(), four(), four(), four()), (four(), four(), four(), four()))
            let from = four(), t = abs(next())
            let to = index % 3 == 0 ? from + four() * 1e-3 : index % 3 == 1 ? four() * 1e-3 - from : four()
            checkAgainstApple(from, to, t)
            let unit = simd.simd_normalize(from)
            let apple = simd.simd_float3x3(simd.simd_quatf(vector: unit)), portable = Matrix3(Quaternion(vector: unit))
            assertClose(scalars(portable.columns), scalars(apple.columns))
            assertClose(scalars(Matrix4(Quaternion(vector: unit)).columns), scalars(simd.simd_float4x4(simd.simd_quatf(vector: unit)).columns))
            assertClose(scalars(Quaternion(portable).vector), scalars(simd.simd_quatf(apple).vector), 2e-6)
        }
    }
    #endif
}

private let portableIdentity = LoomPortableSIMD.matrix_identity_float4x4
