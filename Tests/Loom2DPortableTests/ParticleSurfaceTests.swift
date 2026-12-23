import LoomDeformables
import LoomSIMD
import XCTest

final class ParticleSurfaceTests: XCTestCase {
    func testSoftSurfaceProjectsAgainstTheCapturedRing() throws {
        var body = ParticleBody(kind: .soft, center: .zero, size: SIMD3(2, 1.5, 1), count: 16)
        let first = body.positions[0], second = body.positions[1]
        let edge = second - first
        let midpoint = (first + second) * 0.5
        let outward = simd_normalize(SIMD3(edge.y, -edge.x, 0))
        let radius: Float = 0.1
        let expected = midpoint + outward * radius
        let near = midpoint + outward * (radius * 0.25)
        let far = midpoint + outward * (radius * 2)
        let surface = try XCTUnwrap(ParticleSurface(body))
        body.move(by: SIMD3(5, 0, 0))

        XCTAssertLessThan(simd_distance(surface.project(near, radius: radius), expected), 1e-6)
        XCTAssertEqual(surface.project(far, radius: radius), far)
        XCTAssertEqual(simd_length(surface.project(.zero, radius: radius)), 3 * radius, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(ParticleSurface(body)).project(near, radius: radius), near)
    }
}
