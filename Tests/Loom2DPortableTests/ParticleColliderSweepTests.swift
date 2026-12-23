import LoomDeformables
import LoomSIMD
import XCTest

final class ParticleColliderSweepTests: XCTestCase {
    private let identity = simd_quatf(angle: 0, axis: SIMD3(0, 0, 1))

    func testThinWallStopsThroughAndFarSideEndpointsWithoutRemovingSlide() {
        let wall = ParticleCollider(center: .zero, half: SIMD3(0.125, 2, 0), rotation: identity)
        for x: Float in [0.1, 20] {
            let result = wall.project(SIMD3(x, 1, 0), previous: SIMD3(-3, -1, 0), radius: 0.125)
            XCTAssertEqual(result, SIMD3(-0.25, 1, 0))
        }
        XCTAssertEqual(wall.project(SIMD3(-20, 1, 0), previous: SIMD3(0.25, 0, 0), radius: 0.125), SIMD3(0.25, 1, 0))
    }

    func testRoundedCornerRemovesOnlyInwardRemainderAtFirstContact() {
        let box = ParticleCollider(center: .zero, half: SIMD3(1, 1, 0), rotation: identity, rounded: 0.25)
        let result = box.project(SIMD3(3, 1.3, 0), previous: SIMD3(-3, 1.3, 0), radius: 0.25)
        let hit = SIMD3<Float>(-1.4, 1.3, 0)
        let normal = SIMD3<Float>(-0.8, 0.6, 0)
        let expected = SIMD3<Float>(3, 1.3, 0) + normal * (4.4 * 0.8)
        XCTAssertLessThan(simd_distance(result, expected), 1e-5)
        XCTAssertEqual(simd_dot(result - hit, normal), 0, accuracy: 1e-5)
    }

    func testRotated3DBoxEdgeAndVertex() {
        let rotation = simd_quatf(angle: 0.7, axis: simd_normalize(SIMD3<Float>(1, 2, 3)))
        let center = SIMD3<Float>(3, -1, 2)
        let box = ParticleCollider(center: center, half: SIMD3(1, 2, 3), rotation: rotation, rounded: 0.2, is3D: true)
        for feature: SIMD3<Float> in [SIMD3(1, 0, 3), SIMD3(1, 2, 3)] {
            let normal = simd_normalize(feature)
            let from = center + rotation.act(feature + normal * 5)
            let to = center + rotation.act(feature - normal * 12)
            let expected = center + rotation.act(feature + normal * 0.5)
            XCTAssertLessThan(simd_distance(box.project(to, previous: from, radius: 0.3), expected), 0.0001)
        }
    }

    func testSphereCapsuleAndCornerMisses() {
        for extent: Float in [0, 1] {
            let shape = ParticleCollider(center: .zero, half: SIMD3(0, extent, 0), rotation: identity, rounded: 0.75, is3D: true)
            let through = shape.project(SIMD3(0, 0, 8), previous: SIMD3(0, 0, -8), radius: 0.25)
            XCTAssertEqual(through, SIMD3(0, 0, -1))
            for offset: Float in [1, 1.01] {
                let end = SIMD3<Float>(0, extent + offset, 8)
                XCTAssertEqual(shape.project(end, previous: SIMD3(0, extent + offset, -8), radius: 0.25), end)
            }
            let miss = SIMD3<Float>(0.8, extent + 0.8, 5)
            XCTAssertEqual(shape.project(miss, previous: SIMD3(0.8, extent + 0.8, -5), radius: 0.25), miss)
        }
    }

    func testOneWayUsesSpanAtCrossingNotAtEndpoint() {
        let platform = ParticleCollider(center: .zero, half: SIMD3(1, 0.25, 0), rotation: identity, oneWay: true)
        let end = SIMD3<Float>(4, 9.5, 0)
        XCTAssertEqual(platform.project(end, previous: SIMD3(-4, -10.5, 0), radius: 0.25), SIMD3(4, -0.5, 0))
        let beside = SIMD3<Float>(0, 0.5, 0)
        XCTAssertEqual(platform.project(beside, previous: SIMD3(4, -1.5, 0), radius: 0.25), beside)
        let above = SIMD3<Float>(0, -10, 0)
        XCTAssertEqual(platform.project(above, previous: .zero, radius: 0.25), above)
    }

    func testInitialOverlapAndSeparatingMotionKeepDiscreteSemantics() {
        let sphere = ParticleCollider(center: .zero, half: .zero, rotation: identity, rounded: 0.75)
        let inside = SIMD3<Float>(0.5, 0, 0)
        let outside = SIMD3<Float>(4, 0, 0)
        XCTAssertEqual(sphere.project(inside, previous: inside, radius: 0.25), SIMD3(1, 0, 0))
        XCTAssertEqual(sphere.project(outside, previous: inside, radius: 0.25), outside)
        XCTAssertEqual(sphere.project(outside, previous: SIMD3(1, 0, 0), radius: 0.25), outside)
    }

    func testGrazingFaceAndEntryAfterPassingCorner() {
        let box = ParticleCollider(center: .zero, half: SIMD3(1, 1, 0), rotation: identity)
        let tangent = SIMD3<Float>(5, -1.5, 0)
        XCTAssertEqual(box.project(tangent, previous: SIMD3(-5, -1.5, 0), radius: 0.5), tangent)
        let slide = box.project(SIMD3(4, 0, 0), previous: SIMD3(-4, -3, 0), radius: 0.5)
        XCTAssertEqual(slide, SIMD3(4, -1.5, 0))
    }

    func testTranslatedContactSurvivesWorldSpaceRoundingOnNextStep() {
        let wall = ParticleCollider(center: SIMD3(1000, 0, 0), half: SIMD3(0.1, 2, 0), rotation: identity)
        let target = SIMD3<Float>(1010, 0, 0)
        let contact = wall.project(target, previous: SIMD3(990, 0, 0), radius: 0.02)
        XCTAssertEqual(contact.x, 999.88)
        XCTAssertEqual(wall.project(target, previous: contact, radius: 0.02), contact)
    }

    func testRotatedOneWayPlatformChecksLocalCrossing() {
        let rotation = simd_quatf(angle: 0.6, axis: SIMD3(0, 0, 1))
        let center = SIMD3<Float>(2, 3, 0)
        let platform = ParticleCollider(center: center, half: SIMD3(1, 0.25, 0), rotation: rotation, oneWay: true)
        let start = center + rotation.act(SIMD3(-4, -5.5, 0))
        let end = center + rotation.act(SIMD3(4, 4.5, 0))
        let expected = center + rotation.act(SIMD3(4, -0.5, 0))
        XCTAssertLessThan(simd_distance(platform.project(end, previous: start, radius: 0.25), expected), 1e-5)
        XCTAssertEqual(platform.project(start, previous: end, radius: 0.25), start)
    }

    func testParticleBodyDoesNotCrossThinFloorOrLoseHorizontalMotion() {
        let floor = ParticleCollider(center: .zero, half: SIMD3(2, 0.01, 0), rotation: identity)
        var rope = ParticleBody(kind: .rope, center: SIMD3(0, -1, 0), size: SIMD3(1, 0.1, 0), count: 4,
                                damping: 0, velocity: SIMD3(24, 2400, 0))
        for step in 1...3 {
            rope.step(gravity: SIMD3(0, 10, 0), project: floor.project)
            XCTAssertEqual(rope.center.x, Float(step) * 0.1, accuracy: 1e-5)
            for p in rope.positions { XCTAssertEqual(p.y, -0.01 - rope.radius, accuracy: 1e-5) }
        }
    }
}
