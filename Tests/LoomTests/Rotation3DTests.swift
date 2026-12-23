import LoomCore
import LoomGeometry
import XCTest

final class Rotation3DTests: XCTestCase {
    private func rotation(_ fields: LoomRecord) throws -> LoomRotation3D { try XCTUnwrap(LoomRotation3D(.record(fields))) }

    func testTheFieldsOfTheModifierAreRead() throws {
        let plain = try XCTUnwrap(LoomRotation3D(.double(30)))
        XCTAssertEqual(plain.degrees, SIMD3(0, 30, 0))
        XCTAssertEqual(plain.depth, -1 / 500)
        let x = try rotation(["value": .double(-40), "axis": .string("X"), "perspective": .double(250)])
        XCTAssertEqual(x.degrees, SIMD3(-40, 0, 0))
        XCTAssertEqual(x.depth, -1 / 250)
        let z = try rotation(["angle": .double(10), "axis": .string("z"), "perspective": .double(0)])
        XCTAssertEqual(z.degrees, SIMD3(0, 0, 10))
        XCTAssertEqual(z.depth, 0)
        XCTAssertNil(LoomRotation3D(.null))
        XCTAssertNil(LoomRotation3D(.record(["value": .double(0), "perspective": .double(250)])))
        XCTAssertNil(LoomRotation3D(.double(.infinity)))
    }

    func testTheTransformTurnsAroundEachAxisWithPerspective() throws {
        let turned = try rotation(["value": .double(-60), "perspective": .double(400)]).transform
        XCTAssertEqual(turned.m11, 0.5, accuracy: 1e-12)
        XCTAssertEqual(turned.m22, 1, accuracy: 1e-12)
        XCTAssertEqual(turned.m13, sin(.pi / 3), accuracy: 1e-12)
        XCTAssertEqual(turned.m14, -sin(.pi / 3) / 400, accuracy: 1e-12)
        XCTAssertEqual(turned.m34, -0.5 / 400, accuracy: 1e-12)
        let tipped = try rotation(["value": .double(60), "axis": .string("x"), "perspective": .double(0)]).transform
        XCTAssertEqual(tipped.m11, 1, accuracy: 1e-12)
        XCTAssertEqual(tipped.m22, 0.5, accuracy: 1e-12)
        XCTAssertEqual(tipped.m24, 0)
    }

    func testAViewTurnedPastItsEdgeFacesAway() throws {
        for (angle, away) in [(0.0, false), (89, false), (91, true), (180, true), (269, true), (271, false), (-120, true)] {
            for axis in ["x", "y"] {
                let turned = LoomRotation3D(.record(["value": .double(angle), "axis": .string(axis)]))?.transform ?? .identity
                XCTAssertEqual(turned.facesAway, away, "\(axis) \(angle)")
                XCTAssertEqual(turned.scaledBy(x: -1, y: 1, z: 1).facesAway, away, "\(axis) \(angle)")
            }
            XCTAssertFalse((LoomRotation3D(.record(["value": .double(angle), "axis": .string("z")]))?.transform ?? .identity).facesAway)
        }
    }

    func testHugeAnglesAndTinyPerspectivesStayFinite() throws {
        for (angle, perspective) in [(1e200, 500.0), (-1e308, 500), (30, 1e-320)] {
            let turned = try rotation(["value": .double(angle), "perspective": .double(perspective)]).transform
            for value in [turned.m11, turned.m13, turned.m14, turned.m24, turned.m33, turned.m34] { XCTAssertTrue(value.isFinite, "\(angle) \(perspective)") }
        }
    }

    func testAPointBehindTheEyeIsFlattenedWithoutPerspective() throws {
        let turned = try rotation(["value": .double(-60), "perspective": .double(500)]).transform, flat = turned.flattened(around: CGPoint(x: 600, y: 0))
        XCTAssertEqual(flat.a, 0.5, accuracy: 1e-12)
        XCTAssertEqual(flat.d, 1, accuracy: 1e-12)
        XCTAssertEqual(flat.tx, 0, accuracy: 1e-12)
    }

    func testTheFlatTransformMatchesTheProjectionAroundThePoint() throws {
        let turned = try rotation(["value": .double(50), "perspective": .double(300)]).transform
        func projected(_ x: CGFloat, _ y: CGFloat) -> (x: CGFloat, y: CGFloat) {
            let w = x * turned.m14 + y * turned.m24 + turned.m44
            return ((x * turned.m11 + y * turned.m21) / w, (x * turned.m12 + y * turned.m22) / w)
        }
        let flat = turned.flattened(around: CGPoint(x: 40, y: 20)), step: CGFloat = 1e-5
        let center = projected(40, 20), right = projected(40 + step, 20), down = projected(40, 20 + step)
        XCTAssertEqual(flat.a * 40 + flat.c * 20 + flat.tx, center.x, accuracy: 1e-9)
        XCTAssertEqual(flat.b * 40 + flat.d * 20 + flat.ty, center.y, accuracy: 1e-9)
        XCTAssertEqual(flat.a, (right.x - center.x) / step, accuracy: 1e-5)
        XCTAssertEqual(flat.b, (right.y - center.y) / step, accuracy: 1e-5)
        XCTAssertEqual(flat.c, (down.x - center.x) / step, accuracy: 1e-5)
        XCTAssertEqual(flat.d, (down.y - center.y) / step, accuracy: 1e-5)
    }
}
